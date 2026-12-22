# Pixel skin

Pixel is an 8-bit styled skin for Telegram for macOS, extending `desktop-base`.
It uses a PICO-8-inspired palette in day and night, monospaced type, square
bubbles and chrome, and raster-scaled pixel icons.

## What is in the skin

- `palette.json`: day and night colours (warm paper day theme, deep indigo
  night theme), covering the same palette keys as `skins/tdesktop`.
- `style.json`: square bubbles and controls (`bubbleRadius: 0`,
  `bubbleTail: "none"`, card/profile/navigation/modal radii `0`), monospaced
  font, flat wallpaper, square menus and scrollbars, box-style modals, and
  short 140-180 ms motion.
- `theme.json`: icon roles from `skins/tdesktop` and the `drawer` slot
  (`chatList.leading`) so Settings, Contacts, Calls and the other drawer links
  stay reachable with the tab bar hidden.
- `drawer.loom`: the leading drawer with pixel-shaped avatars, toggle and
  icons (`drawer.mock.json` and `drawer.test.loom` included).
- `components/`: seven pixel component overrides: `BoxCheckbox`,
  `ChatListOnlineDot`, `ChatListTag`, `DatePill`, `ServiceBubble`,
  `TooltipBubble`, `UnreadCount`.
- `icons/`: 25 single-path pixel SVGs (15 main UI icons and 10 drawer icons)
  drawn on integer grids with `data-loom-scaling="raster"`.

## Previewing and checking

```sh
python3 -B skins/pack.py skins/pixel --check
python3 -B skins/pack.py skins/pixel --watch
tools/skins/verify pixel
```

The golden shots (`skins/goldens/pixel.json`) still need to be recorded on
macOS with `tools/skins/verify pixel --update`.

## Design notes

- Tokens and palette carry most of the look; components only remove the
  remaining rounded shapes.
- Text, bubbles and accents keep readable contrast in both day and night
  modes.
- Pixel icons are authored on small grids and scaled by whole points; no
  bitmap assets or fonts are shipped.
