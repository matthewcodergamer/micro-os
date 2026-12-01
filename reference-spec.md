# Reference spec — iOS Control Center and macOS Finder

Measured from `/root/Pictures/Pasted/pasted-2026-12-01-141603.png`
(948×1348, iPadOS Control Center, light wallpaper) and the phone crop
`pasted-2026-12-01-141621.png` (427×468).

The two 720×1600 files (`pasted-2026-12-01-144917.png` and
`pasted-2026-12-01-145133.png`) are the same Google Images result showing
Apple's Control Center **edit** screen; they are used for tile/group anatomy,
not as a screen to reproduce.

Finder is measured from `pasted-2026-12-01-150656.png` (1650×1112, macOS
Finder light, Documents in icon view) and `pasted-2026-12-01-150720.png`
(1208×715, older Finder light, Macintosh HD in icon view with tab bar and
path bar).

## Control Center — iPad, light wallpaper (primary)

Panel: no outer card. Blurred wallpaper backdrop, tiles float directly on it.
Content box: x 501 → 933 (432 px), y 63 → 876 (815 px).
Percentages are of the full 948×1348 screen.

| Element | x,y | w×h | % of screen | colour (hex + alpha) | radius | type |
|---|---|---|---|---|---|---|
| Backdrop | 0,0 | 948×1348 | 100% | blurred wallpaper; tint ≈ #FFFFFF 8% | — | — |
| Content column | 501,63 | 432×813 | 45.6% × 60.3% | — | — | — |
| Tile gap (h) | — | 22 | 2.3% w | — | — | — |
| Tile gap (v) | — | 18–27 | — | — | — | — |
| Wi-Fi pill | 501,63 | 205×92 | 21.6% × 6.8% | fill #9FA0BF over wallpaper ≈ black 19%; rim #FFFFFF 22% | 26 | title 17 w600, sub 15 w400 |
| Wi-Fi icon circle | +10,+24 | 44 | 4.6% w | #FFFFFF 92% | 22 | glyph #0A84FF, 24 |
| Bluetooth circle | 501,179 | 86×89 | 9.1% × 6.6% | #F7F7F7 92% | 43 | glyph #0A84FF, 40 |
| AirDrop circle | 617,179 | 85×89 | 9.0% × 6.6% | #F7F7F7 92% | 43 | glyph #0A84FF, 40 |
| Media tile | 728,63 | 206×202 | 21.7% × 15.0% | same tile fill | 26 | — |
| Album art | +16,+16 | 85×85 | 9.0% w | image | 12 | — |
| Media title | +16,+116 | 174×20 | — | #FFFFFF | — | 17 w600 |
| Media subtitle | +16,+138 | 174×18 | — | #FFFFFF 72% | — | 15 w400 |
| Transport icons | +16,+165 | 24 each | — | #FFFFFF | — | — |
| Focus pill | 501,292 | 205×76 | 21.6% × 5.6% | tile fill | 26 | 17 w600 |
| Focus icon disc | +8,+12 | 52 | — | #FFFFFF 16% | 26 | glyph #FFFFFF 24 |
| Mirror tile | 733,292 | 92×76 | 9.7% × 5.6% | tile fill | 25 | glyph #FFFFFF 30 |
| Stage tile | 839,292 | 92×76 | 9.7% × 5.6% | tile fill | 25 | glyph #FFFFFF 30 |
| Display module | 501,386 | 432×99 | 45.6% × 7.3% | tile fill | 26 | title 17 w600 |
| Display slider track | +16,+58 | 400×30 | — | active #FFFFFF, inactive #FFFFFF 32% | 15 | knob 46×30 capsule |
| Sound module | 501,505 | 432×94 | 45.6% × 7.0% | tile fill | 26 | title 17 w600 |
| Sound slider track | +16,+56 | 400×30 | — | same | 15 | knob 46×30 |
| Dark Mode pill | 501,619 | 205×85 | 21.6% × 6.3% | tile fill | 27 | title 17 w600, sub 15 |
| Dark icon disc | +12,+22 | 44 | — | #FFFFFF 92% | 22 | glyph #000000 88% |
| Voice Memo pill | 728,619 | 206×85 | 21.7% × 6.3% | tile fill | 27 | icon 30 + title 17/sub 15 |
| Quick circle 1 | 501,726 | 94×94 | 9.9% | tile fill + rim | 47 | glyph #FFFFFF 30 |
| Quick circle 2 | 616,726 | 94×94 | 9.9% | tile fill + rim | 47 | glyph 30 |
| Quick circle 3 | 731,726 | 94×94 | 9.9% | tile fill + rim | 47 | glyph 30 |
| Quick circle 4 | 846,726 | 94×94 | 9.9% | tile fill + rim | 47 | glyph 30 |
| Edit Controls pill | 650,845 | 140×31 | 14.8% × 2.3% | #FFFFFF 20%; rim #FFFFFF 18% | 16 | 13 w500 #FFFFFF |

Absent: outer panel card, shadows, thick borders, gradients, headers,
captions under circles, chevrons, close button.

## Control Center — phone crop (secondary)

Same module order at 427 px wide, full-bleed; tiles become white 18–25%
surfaces over the blue wallpaper, white glyphs, sliders full width.
Confirms: full-width layout on phones, no sidebar margin.

## Control Center — edit screen (anatomy reference)

Confirms grouped 2×2 modules, 94 px round controls, 26–28 px radii, white
knobs, group labels only in edit mode, "Search inside image" chrome is not
part of the UI.

## Implementation mapping (Misty content, reference geometry)

| Reference module | Misty module |
|---|---|
| Wi-Fi pill + BT/AirDrop circles | Wi-Fi pill + Linux desktop + battery circles |
| Media tile | Linux desktop tile (wallpaper cover, status, gear/open/lock) |
| Focus pill | Desktop/Mobile experience switch |
| Mirror / Stage tiles | Cursor mode / Lock |
| Display | App brightness dimmer |
| Sound | Linux output volume (real) |
| Dark Mode / Voice Memo | Battery / Memory status |
| Timer/Calculator/Record/Camera | Settings / Desktop / Lock / Close |
| Edit Controls | Opens a small show/hide sheet for Battery + Memory |

## Finder — Documents, icon view (primary, 150656)

Window box: x 97 → 1551 (1455 px), y 66 → 984 (919 px), corner radius 10.
Measured at 2×; a 720×470 Misty window is 0.495× the width, so every size
below is shown both in reference pixels and in the 720 px window.

| Element | ref x,y | ref w×h | 720 px window | colour | radius | type |
|---|---|---|---|---|---|---|
| Window body | 97,66 | 1455×919 | 720×455 | #FFFFFF | 10 | — |
| Sidebar | 97,66 | 250×919 | 124×455 | #E3E1E2 | — | — |
| Sidebar hairline | 346 | 1 | 0.6 | #D6D4D5 | — | — |
| Toolbar | 347,66 | 1205×89 | 596×44 | #FFFFFF | — | no bottom border |
| Traffic lights | +35,+35 | 20 ⌀, gap 16 | +17,+17 | #FF5F57 / #FEBC2E / #28C840 | 10 | 3 lights |
| Sidebar header | +26,+94 | — | +13,+47 | #8A8A8E | — | 11 w600 |
| Sidebar row | +0,+128 | 250×50 | 124×25 | — | — | — |
| Sidebar row content | +26,+0 | — | +13 | icon 17, text 13 | — | gap 10 |
| Sidebar selection | +17,+8 | 232×46 | +8, 4 | #CBC9CE | 6 | 8 px side insets |
| Sidebar icon | +26,+? | 17 | 8.5 | #2E86C8 (blue) | — | SF Symbol weight |
| Back / forward | +293,+34 | 20 | +145,+17 | #8E8E93 | — | 20 px chevrons |
| Title "Documents" | +404,+36 | 137×17 | +200,+18 | #333333 | — | 13 w600 |
| Toolbar buttons | right side | 20 | — | #4A4A4C | — | grid/list/share/tag/more/search |
| Search field | — | — | 160×22 | #EFEFEF | 5 | 12 px hint |
| Grid area | +250,+89 | 1205×830 | 596×411 | #FFFFFF | — | — |
| Grid cell | +306,+145 | 198×225 | 98×111 | — | — | 6 columns at 720 |
| Folder icon | +306,+145 | 103×86 | 51×43 | macOS blue folder art | — | no tile |
| Label | +306,+254 | ≤198×22 | ≤98×11 | #333333 | — | 13, centred, 2 lines |
| Icon → label gap | — | 11 | 5.5 | — | — | — |
| Path bar (150720) | bottom | 35 | 24 | #FFFFFF, top hairline | — | breadcrumb + drive |

Absent: sidebar header backgrounds, toolbar borders, shadows inside the
window, row separators in icon view, selection colour on unselected items.
The window is inactive in the shot (traffic lights bright, selection grey).

## Finder — Macintosh HD, icon view (secondary, 150720)

Confirms: 160 px sidebar, 50 px toolbar, 28 px tab bar under the toolbar,
35 px path bar at the bottom, 8-column icon grid on a 1074 px window,
#EEEEEE sidebar, #F3F3F3 toolbar, white content and path bar.

## Implementation mapping (Misty content, reference geometry)

| Reference element | Misty element |
|---|---|
| Sidebar Favourites | Home, Documents, Downloads, Pictures, Desktop |
| Sidebar iCloud / Locations | Phone storage, Linux root, Trash |
| Toolbar back/forward + title | Files navigation and current folder |
| Toolbar view switch | Icon / list switch |
| Toolbar actions | New folder, paste image, hidden files, search |
| Path bar | Breadcrumb + item count / status |
| Tab bar (secondary ref) | Not implemented: our Files has one window per tab need |
