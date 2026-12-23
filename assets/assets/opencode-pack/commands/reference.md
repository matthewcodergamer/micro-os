---
description: Analyze up to 20 reference images and build UI that matches them
---

Load `misty-reference-match`, `misty-ui-polish`, `misty-screenshots` and
`misty-visual-qa` before doing anything.

## Collect the images
The references are $ARGUMENTS.

- Paths come from the Terminal's Paste button or a drag: every pasted picture
  is saved as `~/Pictures/Pasted/pasted-*.png` and typed into the prompt.
- If no arguments were given, use the image paths in this conversation. If
  there are none, take the 20 newest pictures:
  `ls -t ~/Pictures/Pasted/*.png ~/Pictures/Screenshots/*.png 2>/dev/null | head -20`
- Accept JPEG, WebP, GIF and PNG. Never silently drop an image: say which
  ones you could not open and why.
- Open **all** of them (up to 20) with the read tool. If a picture is too big
  to read clearly, crop and zoom the regions that matter first.

## Measure before you write code
Write `reference-spec.md` with one table per screen/state:

| Element | x,y | w×h | % of screen | colour (hex + alpha) | radius | type |
|---|---|---|---|---|---|---|

For each image:
1. `python3 ~/.config/opencode/tools/misty-image.py info IMAGE`
2. `... pixel IMAGE X Y` for every background, text, separator, accent and
   selected-row colour. Record real hex and alpha, never "dark grey".
3. `... crop IMAGE zoom.png X Y W H --zoom 4` for toolbars, buttons, icons,
   tabs, shadows and corner radii; read the crop to see the exact shape.
4. Record spacing as pixels *and* as a share of the screen: outer margins,
   gaps between rows, icon-to-label gaps, control heights, corner radii,
   hairline widths, opacity of overlays and disabled controls.
5. Note what is absent: borders, gradients, shadows, extra labels.

Group the 20 images by screen and state (light/dark, selected/empty/modal).
Match the primary screen first, then the rest.

## Build and prove it
1. Reuse the app's own theme and components; add tokens instead of hard-coded
   colours.
2. Screenshot the result at the reference's exact size. Put it beside the
   reference with
   `python3 ~/.config/opencode/tools/misty-image.py compare REFERENCE MINE compare.png`
   and look at `compare.png`.
3. Fix the biggest difference (layout, then spacing, then type, then colour),
   screenshot again, repeat.
4. Ask the `misty-visual-qa` subagent to compare the final screenshots with
   the references and list every visible difference.
5. Show the final side-by-side with `misty-show compare.png`.

Report what matches, what still differs and why. Do not say "pixel-perfect"
unless you compared it.
