---
name: misty-reference-match
description: Use when the user gives reference images or names a real product to copy the look of ("make it look like this", "like macOS System Settings", "match the iOS Files app", screenshots attached, up to 20 images pasted into the Terminal). A method to build UI that matches a reference closely, prove it with side-by-side screenshots, and not drift into generic design.
license: MIT
---

# Match a reference, not your idea of it

Users who attach a reference want THAT look. Generic "clean modern UI" is a failure even if it looks fine.

## 0. Get every image in front of you
- Reference paths arrive from the Terminal's Paste button (`~/Pictures/Pasted/pasted-*.png`), drag and drop, or the read tool. Open **all** of them, up to 20, before designing anything.
- Check each one: `python3 ~/.config/opencode/tools/misty-image.py info IMAGE...` (Misty OS has no Pillow).
- Name the screen and state of each image: e.g. "Files — phone, list, selection", "Settings — desktop, dark". Group images of the same screen.
- If an image is blurry or too small to judge, crop and zoom the region (step 1). Never guess a colour or a radius from a thumbnail.

## 1. Study the reference before touching code
Write a spec as a todo list, and `reference-spec.md` with one table per screen. Measure, do not guess:
- **Layout**: regions (sidebar, toolbar, list, tab bar), their sizes as a share of the screen, alignment, gaps. Count the items. Record x/y for every region edge.
- **Spacing**: outer margins, row height, gap between rows, icon-to-label gap, control padding. Give pixels *and* percentages of the screen width.
- **Type**: sizes relative to each other (title vs body vs caption), weights, colours, letter case, line height, truncation. Compare cap heights in a zoomed crop.
- **Colour and opacity**: sample every background, text level, separator, selection, accent, disabled control and overlay:
  `python3 ~/.config/opencode/tools/misty-image.py pixel IMAGE X Y`
  Keep the real hex and alpha (e.g. `#FFFFFF` at 0.55), not "light grey". For translucent panels, compare the panel over two different backgrounds to estimate alpha.
- **Shape**: corner radii, border widths (often none!), shadows (offset, blur, spread, alpha), blur, icon style (filled/outline), icon size, stroke width.
- **What is NOT there**: no card borders, no gradients, no extra outlines. Generated UIs love borders and tinted backgrounds the real thing does not have.
- **States and motion**: selected, pressed, hover, empty, modal, disabled, scroll position, animations if shown.
- If the user names a product but gives no image, look it up (websearch for official screenshots or design docs, e.g. Apple Human Interface Guidelines, Microsoft Fluent 2) before designing.

### Zoom in on detail
```bash
python3 ~/.config/opencode/tools/misty-image.py crop ref.png /tmp/zoom.png X Y W H --zoom 4
```
Use it on the toolbar, every button, tab bar, sidebar selection, separator, corner and shadow. Read the crop, then write down what you see: e.g. "44 px row, 1 px #FFFFFF at 0.12 separator, 10 px radius, 7 px icon-label gap".

## 2. Build with the project's own pieces
- Reuse the app's theme tokens, icon set and components; add new tokens rather than hard-coding colours everywhere.
- Light and dark: if the reference shows one, make that one right first, then derive the other.
- Phone and desktop can need different layouts (iOS Files vs macOS Finder): check which the user meant for each. Match every image the user supplied.

## 3. Compare side by side, then fix the biggest difference
- Screenshot your result at the same size as the reference (`misty-shot`, Playwright, a widget/golden test, or the app's screenshot tooling).
- Put them next to each other:
  ```bash
  python3 ~/.config/opencode/tools/misty-image.py compare reference.png mine.png compare.png
  ```
  Look at `compare.png` yourself.
- List the differences, biggest first (layout > spacing > type > colour > details). Fix the top one, screenshot again. Repeat until a person would call it the same design.
- With up to 20 references, do not stop at one: compare each screen against its own image.
- Ask the `misty-visual-qa` subagent to compare the final screenshots with the references and list every visible difference. Fix what it confirms.
- Show the final side-by-side to the user with `misty-show compare.png`.

## 4. Report honestly
Say what matches and what still differs (e.g. "system blur not available, used a solid tint"). Never call it "pixel-perfect" unless you compared it.
