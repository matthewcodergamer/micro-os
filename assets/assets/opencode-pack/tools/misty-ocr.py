#!/usr/bin/env python3
"""Read text out of pictures on Misty OS with Tesseract.

Misty OS ships Tesseract instead of a cloud OCR service, so screenshots and
photos never leave the phone. All commands print plain text.

Examples:
  misty-ocr.py text shot.png
  misty-ocr.py text shot.png --crop 0 600 412 300 --scale 2   # small UI text
  misty-ocr.py text shot.png --psm 6                          # one block
  misty-ocr.py tsv shot.png                                   # words + positions
  misty-ocr.py langs
"""
import argparse
import os
import shutil
import subprocess
import sys
import tempfile


def die(message):
    print(f"misty-ocr: {message}", file=sys.stderr)
    raise SystemExit(1)


def require(tool):
    if shutil.which(tool) is None:
        die(f"{tool} is not installed; run: apt-get install -y tesseract-ocr tesseract-ocr-eng")


def probe(path):
    require("ffprobe")
    try:
        raw = subprocess.check_output(
            [
                "ffprobe",
                "-v", "error",
                "-select_streams", "v:0",
                "-show_entries", "stream=width,height",
                "-of", "csv=p=0",
                path,
            ],
            stderr=subprocess.STDOUT,
        ).decode().strip()
    except subprocess.CalledProcessError as error:
        die((error.output or b"").decode("utf-8", "replace").strip() or f"cannot read {path}")
    width, height = raw.split(",")[:2]
    return int(width), int(height)


def prepare(image, scale, crop):
    """Returns (path to OCR, temporary path or None). ffmpeg only when needed."""
    if scale == 1 and crop is None:
        return image, None
    require("ffmpeg")
    width, height = probe(image)
    filters = []
    if crop is not None:
        x, y, w, h = crop
        if x < 0 or y < 0 or w <= 0 or h <= 0 or x + w > width or y + h > height:
            die(f"crop {x},{y} {w}x{h} is outside {width}x{height}")
        filters.append(f"crop={w}:{h}:{x}:{y}")
    if scale != 1:
        filters.append(f"scale=iw*{scale}:ih*{scale}:flags=lanczos")
    handle, path = tempfile.mkstemp(prefix="misty-ocr-", suffix=".png")
    os.close(handle)
    result = subprocess.run(
        ["ffmpeg", "-v", "error", "-y", "-i", image, "-vf", ",".join(filters), "-frames:v", "1", path],
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
    )
    if result.returncode != 0:
        os.unlink(path)
        die((result.stderr or b"").decode("utf-8", "replace").strip())
    return path, path


def ocr(image, lang, psm, mode):
    common = ["tesseract", image, "stdout", "-l", lang, "--psm", str(psm)]
    if mode == "tsv":
        common.append("tsv")
    result = subprocess.run(common, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    if result.returncode != 0:
        die((result.stderr or b"").decode("utf-8", "replace").strip())
    return result.stdout.decode("utf-8", "replace")


def lang_names():
    require("tesseract")
    result = subprocess.run(
        ["tesseract", "--list-langs"], stdout=subprocess.PIPE, stderr=subprocess.PIPE
    )
    if result.returncode != 0:
        die((result.stderr or b"").decode("utf-8", "replace").strip())
    names = [line.strip() for line in result.stdout.decode().splitlines() if line.strip()]
    return [name for name in names if name != "osd" and not name.startswith("List")]


def cmd_text(args):
    require("tesseract")
    many = len(args.images) > 1
    for image in args.images:
        if not os.path.exists(image):
            die(f"no such file: {image}")
        source, temporary = prepare(image, args.scale, args.crop)
        try:
            text = ocr(source, args.lang, args.psm, "text")
        finally:
            if temporary:
                os.unlink(temporary)
        text = text.strip()
        if many:
            print(f"== {image} ==")
        print(text if text else "(no text found)")
        if many:
            print()


def cmd_tsv(args):
    require("tesseract")
    for image in args.images:
        if not os.path.exists(image):
            die(f"no such file: {image}")
        source, temporary = prepare(image, args.scale, args.crop)
        try:
            print(ocr(source, args.lang, args.psm, "tsv").rstrip())
        finally:
            if temporary:
                os.unlink(temporary)


def cmd_langs(args):
    require("tesseract")
    for name in lang_names():
        print(name)


def cmd_check(args):
    require("tesseract")
    version = subprocess.check_output(["tesseract", "--version"], stderr=subprocess.STDOUT).decode()
    print(version.splitlines()[0])
    langs = lang_names()
    print("languages:", ", ".join(langs) if langs else "none")
    if "eng" not in langs:
        die("English data is missing; run: apt-get install -y tesseract-ocr-eng")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="command", required=True)

    text = sub.add_parser("text", help="recognized text, one block per picture")
    tsv = sub.add_parser("tsv", help="one line per word with confidence and coordinates")
    for command in (text, tsv):
        command.add_argument("images", nargs="+")
        command.add_argument("--lang", default="eng", help="language code, e.g. eng or deu")
        command.add_argument(
            "--psm",
            type=int,
            default=3,
            help="page segmentation: 3 auto, 4 columns, 6 one block, 7 one line, 11 sparse text",
        )
        command.add_argument("--scale", type=float, default=1.0, help="upscale before OCR (2 helps small text)")
        command.add_argument(
            "--crop",
            nargs=4,
            type=int,
            metavar=("X", "Y", "W", "H"),
            help="read only this rectangle",
        )

    langs = sub.add_parser("langs", help="installed language codes")
    langs.set_defaults(func=cmd_langs)
    checks = sub.add_parser("check", help="is Tesseract ready?")
    checks.set_defaults(func=cmd_check)

    text.set_defaults(func=cmd_text)
    tsv.set_defaults(func=cmd_tsv)

    args = parser.parse_args()
    args.func(args)


if __name__ == "__main__":
    main()
