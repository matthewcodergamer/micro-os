# Misty OS wallpapers

| File | Name | Source | License |
| --- | --- | --- | --- |
| `valley.jpg` | Valley (default) | “Photo of Valley” by Aniket Doele, via elementary OS wallpapers — https://unsplash.com/photos/M6XC789HLe8 | Unsplash License |
| `pier.jpg` | Pier | “Sunset by the Pier”, via elementary OS wallpapers — https://unsplash.com/photos/ces8_Bo7bhQ | CC0 (Unsplash, pre-2017) |
| `halfdome.jpg` | Half Dome | “Snow-Capped Mountain”, via elementary OS wallpapers — https://www.pexels.com/photo/photo-of-snow-capped-mountain-during-evening-2440024/ | Pexels License |
| `dolomites.jpg` | Dolomites | “Canazei Granite Ridges”, via elementary OS wallpapers — https://unsplash.com/photos/yrwpJwDNSHE | CC0 (Unsplash, pre-2017) |
| `meadow.jpg` | Meadow | “A Large Body of Water Surrounded By Mountains” by Peter Thomas, via elementary OS wallpapers — https://unsplash.com/photos/Dxod5pdRtsk | Unsplash License |
| `misty.jpg` | Misty Sky | Misty OS original | Project asset |
| `dusk.jpg` | Dusk | Misty OS original (previously `sequoia.jpg`) | Project asset |

Photos were resized to 2880 px on the long edge. License details for the
elementary OS collection: https://github.com/elementary/wallpapers/blob/deb-packaging/debian/copyright

`blur/` holds a 360 px, heavily blurred and saturated copy of every wallpaper.
The shell draws it behind the menu bar, Dock, widgets and panels to get a
frosted-glass look without a live `BackdropFilter` (which can blank the
native X11 surface on some GPUs). Regenerate both together with
`python3 tool/make_wallpapers.py` when adding a wallpaper.
