---
name: misty-ui-polish
description: Use for UI and visual design work, especially "make it look like macOS/iOS" or matching a reference image - icons, layouts, animations, spacing, colours, dark and light themes. A method to get pixel-level fidelity instead of "roughly similar".
license: MIT
---

# Pixel-level UI work

1. **Study the reference first.** Open the reference image (or the real app's screenshot) and list what makes it look right: sizes, corner radius, spacing, font weights, colours, shadows, blur, borders, motion. Name concrete values ("13 pt semibold title, 6 px radius, 1 px hairline at 10% black").
2. **Take a "before" screenshot** of the current UI (`misty-screenshots`).
3. **Change the details that matter most** first: layout and proportions, then typography, then colour, then shadows and motion.
4. **Use the project's design tokens** (theme files, colour constants) instead of new hard-coded values, unless the token itself is wrong.
5. **Take an "after" screenshot and compare** side by side with the reference. Look for misalignment, cut-off text, inconsistent spacing, wrong colours in dark and light themes, and touch targets smaller than about 44 px on phones.
6. **Check every size you support**: phone portrait, landscape, tablet or desktop.
7. **Show the user** before and after with `misty-show before.png after.png`.

## Rules
- Keep what the user said they love. Change only what they asked about.
- Smooth beats flashy: 150-300 ms ease-out animations, no jank. On low-RAM phones, avoid heavy blur, large images and endless animations.
- Real assets beat imitations: use the official logo or icon for third-party brands only when the project allows it.
