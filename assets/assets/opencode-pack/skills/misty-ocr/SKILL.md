---
name: misty-ocr
description: Use when the user wants text read out of a screenshot or photo - "extract the text", "what does this say", "OCR this", an error message in a picture, labels or values to copy out of a UI - or when a reference image contains text you need to compare. Runs locally with Tesseract; nothing is uploaded.
license: MIT
---

# Read the text, then check it

Pictures arrive from the Terminal's Paste button (`~/Pictures/Pasted/`), drag
and drop, or the read tool. Misty OS has no Pillow and no cloud OCR: Tesseract
is bundled and every picture stays on the phone.

```bash
python3 ~/.config/opencode/tools/misty-ocr.py check
```

If it reports Tesseract missing: `apt-get install -y tesseract-ocr tesseract-ocr-eng`.

## 0. Look before reading
Open every image with the read tool and note the size and where text sits. Run
`misty-image.py info IMAGE` when you need the pixel size for a crop. If there is
one small label you care about, crop to it instead of OCR-ing the whole screen.

## 1. Read it
```bash
python3 ~/.config/opencode/tools/misty-ocr.py text shot.png
```

| Situation | Flag |
| --- | --- |
| Normal screenshot or document | (default `--psm 3`) |
| One block of UI text (a panel, a dialog) | `--psm 6` |
| Scattered labels, icons with captions | `--psm 11` |
| One line (a title, a value) | `--psm 7` |
| Multi-column page | `--psm 4` |
| Text is small or the picture is low-res | `--crop X Y W H --scale 2` (try 3 for tiny text) |
| Another language | `--lang deu` (list them: `misty-ocr.py langs`; combine: `--lang deu+eng`) |

Several images in one call are separated by `== path ==`. A crop uses the same
`X Y W H` convention as `misty-image.py crop`. If a whole-screen read looks
mangled, crop the region and read that; tesseract does better on a clean block.

## 2. Pin words to pixels
`tsv` prints one line per word: page, block, paragraph, line, word number,
left, top, width, height, confidence, text.

```bash
python3 ~/.config/opencode/tools/misty-ocr.py tsv shot.png --psm 6
python3 ~/.config/opencode/tools/misty-ocr.py tsv shot.png | awk -F'\t' '$12=="Downloads" {print $7,$8,$9,$10,$11}'
```

Use the coordinates to crop the exact word and look at it when the value
matters. Low confidence (`$11` under ~70) or an empty text column means "do not
trust this word yet".

## 3. Trust, but verify
OCR is evidence, not truth. Tesseract regularly confuses:
- `O`/`0`, `I`/`l`/`1`, `S`/`5`, `B`/`8`, `Z`/`2`, `rn`/`m`, `cl`/`d`
- quotes and dashes, thin fonts, letter-spaced headings, coloured text on
  coloured backgrounds, rotated or perspective photos.

For token IDs, hashes, file paths, versions, prices, dates, error codes and any
value the user will act on: crop that word at 3-4x and read it yourself, or say
plainly that the image is not clear enough. Never fill a gap with a plausible
guess, and never present a whole OCR dump as if every character is confirmed.

When the user asked for one value, answer with that value and where it was;
keep the rest of the dump out of the reply.

## 4. Combine with the other skills
- Reference screenshots: OCR the labels, values and dimensions, then use
  `misty-reference-match` for colour, spacing and shape. Text read wrong makes
  the rebuilt UI wrong.
- An error in a screenshot: extract it, then load `misty-debugging` and follow
  the text, not the picture's mood.
- A website or app screenshot: pair the OCR with looking at the image, so
  layout and text agree.

## 5. Report
Say what was read and how sure you are: quote exact strings, give the picture
and region, and mark anything you could not confirm. If you installed or
updated Tesseract, say so in one line.
