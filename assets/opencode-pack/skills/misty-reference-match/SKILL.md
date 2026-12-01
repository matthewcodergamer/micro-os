---
name: misty-reference-match
description: Use when the user gives reference images or names a real product to copy the look of ("make it look like this", "like macOS System Settings", "match the iOS Files app", screenshots attached). A method to build UI that matches a reference closely, prove it with side-by-side screenshots, and not drift into generic design.
license: MIT
---

# Match a reference, not your idea of it

Users who attach a reference want THAT look. Generic "clean modern UI" is a failure even if it looks fine.

## 1. Study the reference before touching code
Look at every image closely and write a spec as a todo list. Measure, do not guess:
- **Layout**: regions (sidebar, toolbar, list, tab bar), their sizes as a share of the screen, alignment, gaps. Count the items.
- **Type**: sizes relative to each other (title vs body vs caption), weights, colours, letter case.
- **Colour**: background(s), separators, selection, accent, text levels. Sample them (`python3 -c` with Pillow: `Image.open(p).convert("RGB").getpixel((x, y))`) instead of eyeballing.
- **Shape**: corner radii, borders (often none!), shadows, blur, icon style (filled or outline, size).
- **What is NOT there**: no card borders, no gradients, no extra outlines. Generated UIs love borders and tinted backgrounds that the real thing does not have.
- **States and motion**: selected, pressed, empty, scroll behaviour, animations if shown.
If the user names a product but gives no image, look it up (websearch for official screenshots or design docs, e.g. Apple Human Interface Guidelines, Microsoft Fluent 2) before designing.

## 2. Build with the project's own pieces
- Reuse the app's theme tokens, icon set and components; add new tokens rather than hard-coding colours everywhere.
- Light and dark: if the reference shows one, make that one right first, then derive the other.
- Phone and desktop can need different layouts (iOS Files vs macOS Finder): check which the user meant for each.

## 3. Compare side by side, then fix the biggest difference
- Screenshot your result at the same size as the reference (`misty-shot`, Playwright, a widget/golden test, or the app's screenshot tooling).
- Put them next to each other and look:
  ```bash
  python3 - <<'PY'
  from PIL import Image
  a, b = Image.open("reference.png").convert("RGB"), Image.open("mine.png").convert("RGB")
  b = b.resize((int(b.width * a.height / b.height), a.height))
  out = Image.new("RGB", (a.width + b.width + 20, a.height), "white"); out.paste(a, (0, 0)); out.paste(b, (a.width + 20, 0))
  out.save("compare.png")
  PY
  misty-show compare.png
  ```
- List the differences, biggest first (layout > spacing > type > colour > details). Fix the top one, screenshot again. Repeat until a person would call it the same design.
- Show the final side-by-side to the user with `misty-show`.

## 4. Report honestly
Say what matches and what still differs (e.g. "system blur not available, used a solid tint"). Never call it "pixel-perfect" unless you compared it.
