---
name: misty-screenshots
description: Use for anything visual - web pages, app UI, charts, games, GitHub or CI pages - and whenever the user would want to see a result. How to take screenshots on Misty OS, look at them yourself, and show them to the user as stacked thumbnails in the Terminal.
license: MIT
---

# Screenshots: take, look, show

## Take
- **A web page or local dev server:** `misty-shot http://127.0.0.1:5173 [out.png] [--mobile] [--size 1280x800]`. It uses headless Chromium and shows the result automatically.
- **Pages that need clicks, typing or a login** (GitHub, CI dashboards, forms): use the Playwright MCP tools - navigate, interact, then take a screenshot with the Playwright screenshot tool. Misty shows Playwright screenshots automatically.
- **A program you generated an image with** (matplotlib, Pillow, a game frame, a diagram): save it as PNG.

## Look
- If your model can see images, open the PNG with the read tool and check it carefully: layout, alignment, cut-off text, colours, empty areas, error messages on the page.
- If it cannot, check the page another way: the Playwright accessibility snapshot, the DOM, or the console messages.
- Compare with what the user asked for or with their reference image. Fix and take a new screenshot; never declare a UI done from the code alone.

## Show
- Run `misty-show file1.png [file2.png ...]` (`-t "title"` adds a caption). The images appear as stacked screenshot thumbnails under the user's Terminal; they tap to flip through them full screen. Copies are kept in `~/Pictures/Screenshots`.
- Show the final state, plus "before and after" when you changed something visual.
- Showing the same file twice is harmless: duplicates are ignored.
- GitHub and CI: after checking a run or a pull request, screenshot the page (Playwright) so the user sees the result.

## Tips
- Desktop size 1280x800; phone size `--mobile` (390x844).
- Wait for the page to finish loading; for slow pages use `misty-shot URL --wait 10000`.
- Never screenshot pages that show secrets (tokens, passwords, API keys).
