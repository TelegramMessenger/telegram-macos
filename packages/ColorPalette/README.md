# ColorPalette

The palette model behind every theme: `ColorPalette`, its 119 colour keys (`PaletteColor`), accent colours, and the built-in palettes. The built-in palettes are data, one JSON file per theme in `Sources/ColorPalette/Palettes/`. Skins use the same format to supply a palette or override part of one.

## Built-in palettes

- There is one file per `TelegramBuiltinTheme`: `day`, `dayClassic`, `dark`, `nightAccent`, `system`, `monochrome` and `monochromeDark`. `whitePalette`, `dayClassicPalette` and the other globals load their file once, the first time they are used.
- The app and the share extension read the files from `ColorPalette_ColorPalette.bundle/Contents/Resources/Palettes/` in their own resources, without opening an `NSBundle`. Other Apple hosts, such as test runners and labs, look for the bundle next to the ColorPalette binary, then among the loaded bundles and frameworks, and last through `Bundle.module`. Xcode-hosted package tests need that search, because ColorPalette is linked inside `SharedCore.framework` there. On Linux and Windows the package uses its SwiftPM resource bundle directly.
- A built-in file lists every `PaletteColor` key in `PaletteColor` order, plus `bubbleBackground_outgoing` and `wallpaper`. Anything else stops the app at first use. `PaletteGoldenTests` catches it first.
- `PaletteGoldenTests` pins every colour of every built-in palette and its accent, media, wallpaper and import variants. The digests were recorded from the Swift palettes this data replaced. If you change a colour on purpose, re-record with `PALETTE_GOLDEN_RECORD=1 swift test --filter PaletteGoldenTests` and say why in the commit. `PaletteCodingGoldenTests` in ThemeSettings pins the stored-settings bytes the same way.
- `system.json` holds the static colours of the system theme. On macOS 10.14 and later, `LiveSystemPalette` replaces about 40 keys with the current system accent and system colours each time they are read. The accent comes from `Platform.current.application.accentColor`; when the platform has none, the keys that follow it keep their `system.json` colours. Like the old code, the live palette exports and stores no colours; snapshots (`withUpdatedName`) do.

## The format

```json
{
  "name": "Sunset",
  "parent": "nightAccent",
  "isDark": true,
  "tinted": false,
  "wallpaper": "none",
  "copyright": "Telegram",
  "accentList": ["#ff8800", {"accent": "#3a7bd5", "messages": ["#3a7bd5", "#00d2ff"]}],
  "colors": {
    "accent": "#ff8800",
    "background": "#101010",
    "grayHighlight": "darker(#101010, 0.08)",
    "vibrant": "#808080:0.1",
    "bubbleBackground_outgoing": ["#ff8800", "#aa3300"]
  }
}
```

| Field | Meaning | Default |
|---|---|---|
| `name` | Palette name, shown and stored with the theme | required |
| `parent` | Built-in theme the palette derives from: accent rules, monochrome rules, and the colours it doesn't list. A raw value (`dayClassic`) or an old display name (`Day Classic`, `Night Blue`) | `dayClassic` |
| `isDark`, `tinted` | Dark appearance; tint the surfaces with the accent colour | `false` |
| `wallpaper` | `none`, `builtin`, `#rrggbb` or `t.me/bg/<slug>` | the fallback palette's |
| `copyright` | Free text | `Telegram` |
| `accentList` | Accent colours offered in Appearance: a colour, or `{"accent", "messages"}` with the outgoing bubble colours | empty |
| `colors` | Colour keys (below) and `bubbleBackground_outgoing`, a list of one or more colours for the outgoing bubble gradient | empty |

Colour values:

- `#rrggbb`: opaque device RGB;
- `#rrggbb:alpha`: with alpha from 0 to 1, such as `#ffffff:0.55`;
- `darker(<colour>, <amount>)`: `NSColor.darker(amount:)` of a colour. The built-in palettes use it where the original colour was computed this way; it gives a different colour space, not just different numbers.

Keys are the `PaletteColor` case names. `.palette` export (`ColorPalette.toString`) and stored theme settings use the same names. For imported palettes, the old names `blueIcon`, `blueIconBubble_incoming` and `blueIconBubble_outgoing` still fill the `accentIcon` keys. `bubbleBackgroundTop_outgoing` and `bubbleBackgroundBottom_outgoing` fill the outgoing gradient when `bubbleBackground_outgoing` is missing.

The file is plain JSON: strings, `true`/`false`, arrays and objects, with no numbers or `null`. An unknown top-level field, a value of the wrong type, or a colour that doesn't parse throws `PaletteFile.Error.invalid(<field or key>)`. An unknown colour key is ignored, so a skin written for a newer app still loads; `.palette` import does the same.

## Supplying or overriding a palette

```swift
let file = try PaletteFile(json: data)
let palette = file.palette()
let override = file.palette(from: theme.colors)
```

- `palette()` takes every colour the file doesn't list from the `parent` built-in palette. `palette(from:)` takes them from the palette you pass, so a skin can change a few keys of the current theme.
- The result is a non-native palette (`isNative == false`), the same kind of value `importPalette(contents:)` returns for a `.palette` file, and it goes through the same readability rules:
  - 15 base keys are made opaque;
  - text, icon and link colours too close to their background are replaced;
  - alpha is raised to at least 0.6 on every key except `listBackground`, `listGrayText`, `grayHighlight`, `selectMessage`, `selectMessageBubble`, `focusAnimationColor`, `premium` and `vibrant`.
- Use it wherever an imported palette is used. Accent colours (`withAccentColor`), wallpapers, cloud themes and `.palette` export all work on it.
- Give a skin palette its own `name`. A built-in name makes name-based lookups treat it as that built-in theme: `withoutAccentColor()` returns the built-in, and `TelegramBuiltinTheme(paletteName:)` matches it.

## Adding a colour

1. Add the case to `PaletteColor`, to `Key` in `rust/palette-file/src/rules.rs` and a getter to `ColorPalette`, all at the position where the key belongs.
2. Add the colour at the same position in every built-in JSON file.
3. If the key must stay opaque, keep its alpha, follow the accent colour or follow the media bubble colours, add it to `OPAQUE`, `KEEPS_ALPHA`, `take_accent` or `media` in `rules.rs`.
4. Re-record the golden fixtures in ColorPalette and ThemeSettings (`PALETTE_GOLDEN_RECORD=1 swift test` in each package). The new key changes `colorSignature` and the stored bytes, and the commit should say so.
