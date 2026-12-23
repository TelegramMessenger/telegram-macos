import XCTest
import Colors
import PlatformServices
@testable import ColorPalette
@testable import PlatformServices

final class PaletteGoldenTests: XCTestCase {
    private static let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("palette-golden.json")

    private static let builtins: [ColorPalette] = [whitePalette, nightAccentPalette, dayClassicPalette, darkPalette, monochromePalette, monochromeDarkPalette]

    private static let extraAccents: [(name: String, color: PaletteAccentColor)] = [
        ("violet", PaletteAccentColor(PlatformColor(rgb: 0x6341b0))),
        ("violet-light-dark", PaletteAccentColor(PlatformColor(rgb: 0x6341b0), [PlatformColor(rgb: 0xf8ebe3), PlatformColor(rgb: 0x191931)])),
        ("violet-dark-light", PaletteAccentColor(PlatformColor(rgb: 0x6341b0), [PlatformColor(rgb: 0x191931), PlatformColor(rgb: 0xf8ebe3)])),
        ("yellow-single", PaletteAccentColor(PlatformColor(rgb: 0xffd60a), [PlatformColor(rgb: 0xf8ebe3)])),
        ("srgb-pink", PaletteAccentColor(PlatformColor(red: 0.9, green: 0.3, blue: 0.4, alpha: 1))),
        ("black", PaletteAccentColor(PlatformColor(rgb: 0x000000))),
        ("white", PaletteAccentColor(PlatformColor(rgb: 0xffffff))),
    ]

    private static let importCases: [(name: String, colors: [String: PlatformColor], outgoing: [PlatformColor])] = [
        ("partial", [
            "text": PlatformColor(rgb: 0x123456),
            "grayTransparent": PlatformColor(rgb: 0x445566, alpha: 0.2),
            "listBackground": PlatformColor(rgb: 0x223344, alpha: 0.3),
            "blueIcon": PlatformColor(rgb: 0x334455),
            "blueIconBubble_incoming": PlatformColor(rgb: 0x556677),
            "bubbleBackgroundTop_outgoing": PlatformColor(rgb: 0x112233),
            "bubbleBackgroundBottom_outgoing": PlatformColor(rgb: 0x445566),
        ], []),
        ("explicit-outgoing", [
            "bubbleBackgroundTop_outgoing": PlatformColor(rgb: 0x112233),
            "accentIcon": PlatformColor(rgb: 0x010203),
            "blueIcon": PlatformColor(rgb: 0x040506),
        ], [PlatformColor(rgb: 0xaabbcc), PlatformColor(rgb: 0xddeeff, alpha: 0.5)]),
        ("too-close", [
            "background": PlatformColor(rgb: 0x202020),
            "text": PlatformColor(rgb: 0x202020),
            "link": PlatformColor(rgb: 0x202021),
            "accent": PlatformColor(rgb: 0x202020),
            "grayText": PlatformColor(rgb: 0x212121),
            "accentSelect": PlatformColor(rgb: 0x202020, alpha: 0.4),
            "bubbleBackground_incoming": PlatformColor(rgb: 0xffffff),
            "textBubble_incoming": PlatformColor(rgb: 0xffffff),
            "textBubble_outgoing": PlatformColor(rgb: 0xfefefe),
            "grayIconBubble_outgoing": PlatformColor(rgb: 0xffffff, alpha: 0.3),
        ], [PlatformColor(rgb: 0xffffff)]),
        ("empty", [:], []),
    ]

    static func describe(_ color: PlatformColor) -> String {
        let color = color.sRGB
        return "\(Double(color.redComponent)) \(Double(color.greenComponent)) \(Double(color.blueComponent)) \(Double(color.alphaComponent))"
    }

    static func namedColors(_ palette: ColorPalette) -> [(name: String, color: PlatformColor)] {
        return palette.namedColors
    }

    static func record(_ palette: ColorPalette, keys: [(name: String, path: KeyPath<ColorPalette, PlatformColor>)] = paletteGoldenKeys) -> String {
        var lines = ["meta \(palette.name) | dark \(palette.isDark) | tinted \(palette.tinted) | native \(palette.isNative) | parent \(palette.parent.rawValue) | wallpaper \(palette.wallpaper.toString) | copyright \(palette.copyright)"]
        for accent in palette.accentList {
            lines.append("accentList \(describe(accent.accent)) / \(accent.messages.map { $0.map(describe).joined(separator: ", ") } ?? "nil")")
        }
        for key in keys {
            lines.append("\(key.name) \(describe(palette[keyPath: key.path]))")
        }
        lines.append("bubbleBackground_outgoing \(palette.bubbleBackground_outgoing.map(describe).joined(separator: ", "))")
        lines.append("blendedOutgoingColors \(describe(palette.blendedOutgoingColors))")
        lines.append("underSelectedColor \(describe(palette.underSelectedColor))")
        lines.append("elevatedBackground \(describe(palette.elevatedBackground))")
        lines.append("listSelectionBackground \(describe(palette.listSelectionBackground))")
        lines.append("listSelectionText \(describe(palette.listSelectionText))")
        lines.append("listSelectionGrayText \(describe(palette.listSelectionGrayText))")
        lines.append("hasSubtleListSelection \(palette.hasSubtleListSelection)")
        lines.append("appearance \(palette.appearance)")
        lines.append("colorSignature \(palette.colorSignature)")
        for index in -1..<8 {
            let colors = palette.peerColors(index)
            lines.append("peerColors \(index) \(describe(colors.top)) \(describe(colors.bottom))")
        }
        for fill in [PlatformColor(rgb: 0xffffff), PlatformColor(rgb: 0x000000), PlatformColor(rgb: 0x2481cc), PlatformColor(rgb: 0xffd60a)] {
            lines.append("onFill \(describe(fill)) -> \(describe(palette.onFillColor(fill)))")
        }
        for named in namedColors(palette) {
            lines.append("named \(named.name) \(describe(named.color))")
        }
        lines.append("toString")
        lines.append(palette.toString)
        return lines.joined(separator: "\n")
    }

    static func records() -> [(id: String, palette: ColorPalette)] {
        var result: [(id: String, palette: ColorPalette)] = []
        for base in builtins {
            let id = base.name
            result.append((id, base))
            for (index, accent) in base.accentList.enumerated() {
                result.append(("\(id).accent\(index)", base.withAccentColor(accent)))
                result.append(("\(id).accent\(index).untinted", base.withAccentColor(accent, disableTint: true)))
            }
            for accent in extraAccents {
                let tinted = base.withAccentColor(accent.color)
                result.append(("\(id).\(accent.name)", tinted))
                result.append(("\(id).\(accent.name).untinted", base.withAccentColor(accent.color, disableTint: true)))
                result.append(("\(id).\(accent.name).media", tinted.withMediaBubbleColors(fill: PlatformColor(rgb: 0x223344), text: PlatformColor(rgb: 0xffffff), accent: PlatformColor(rgb: 0x88aaff))))
                result.append(("\(id).\(accent.name).wallpaper", tinted.withUpdatedWallpaper(.color(PlatformColor(rgb: 0x123456)))))
                result.append(("\(id).\(accent.name).cleared", tinted.withoutAccentColor()))
            }
            result.append(("\(id).media.dark", base.withMediaBubbleColors(fill: PlatformColor(rgb: 0x223344), text: PlatformColor(rgb: 0xffffff), accent: PlatformColor(rgb: 0x88aaff))))
            result.append(("\(id).media.light", base.withMediaBubbleColors(fill: PlatformColor(rgb: 0xf0f0f0, alpha: 0.5), text: PlatformColor(rgb: 0x111111), accent: PlatformColor(rgb: 0x2481cc))))
            for wallpaper in [PaletteWallpaper.none, .builtin, .color(PlatformColor(rgb: 0x123456)), .url("https://t.me/bg/sample")] {
                result.append(("\(id).wallpaper.\(wallpaper.toString)", base.withUpdatedWallpaper(wallpaper)))
            }
            result.append(("\(id).renamed", base.withUpdatedName("Renamed")))
        }
        for theme in [TelegramBuiltinTheme.day, .dayClassic, .dark, .nightAccent, .monochrome, .monochromeDark] {
            for item in importCases {
                let colors = item.colors
                let palette = makeThemePalette(
                    isNative: false, isDark: theme.palette.isDark, tinted: theme.palette.tinted, name: "Imported", parent: theme,
                    wallpaper: nil, copyright: "Someone", accentList: [], outgoingColors: item.outgoing, color: { colors[$0] }
                )
                result.append(("import.\(theme.rawValue).\(item.name)", palette))
                result.append(("import.\(theme.rawValue).\(item.name).from-dark", makeThemePalette(
                    isNative: true, isDark: true, tinted: false, name: "Derived", parent: theme,
                    wallpaper: .builtin, copyright: "Telegram", accentList: [PaletteAccentColor(PlatformColor(rgb: 0x112233))],
                    outgoingColors: item.outgoing, from: darkPalette, color: { colors[$0] }
                )))
            }
        }
        return result
    }

    static func themeTable() -> String {
        var lines: [String] = []
        for raw in ["Day", "day", "Day Classic", "dayClassic", "Dark", "dark", "Tinted Blue", "Night Blue", "nightAccent", "System", "system", "Monochrome", "monochrome", "Monochrome Dark", "monochromeDark", "Mojave", "unknown", ""] {
            let theme = TelegramBuiltinTheme(rawValue: raw)
            lines.append("theme \(raw) -> \(theme?.rawValue ?? "nil") \(theme.map { "\($0.palette.name) monochrome \($0.isMonochrome)" } ?? "")")
        }
        let globals: [(name: String, palette: ColorPalette)] = [
            ("white", whitePalette), ("nightAccent", nightAccentPalette), ("dayClassic", dayClassicPalette), ("dark", darkPalette),
            ("system", systemPalette), ("monochrome", monochromePalette), ("monochromeDark", monochromeDarkPalette),
        ]
        for global in globals {
            let theme = TelegramBuiltinTheme.allCasesForTests.first { $0.palette === global.palette }
            lines.append("global \(global.name) -> \(global.palette.name) theme \(theme?.rawValue ?? "nil")")
        }
        for name in ["day", "Night Blue", "nightAccent", "Dark", "dark", "dayClassic", "system", "monochrome", "monochromeDark", "Mojave", "Custom"] {
            let renamed = dayClassicPalette.withUpdatedName(name)
            let result = renamed.withoutAccentColor()
            let identity = result === renamed ? "self" : (globals.first { $0.palette === result }?.name ?? "other")
            lines.append("withoutAccentColor \(name) -> \(identity)")
        }
        return lines.joined(separator: "\n")
    }

    static func digest(_ text: String) -> String {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in text.utf8 {
            hash = (hash ^ UInt64(byte)) &* 0x100000001b3
        }
        return String(format: "%016llx", hash)
    }

    private static func dump(_ texts: [String: String], to directory: String) throws {
        try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        for (id, text) in texts {
            let name = id.replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: ":", with: "_")
            try text.write(toFile: (directory as NSString).appendingPathComponent(name + ".txt"), atomically: true, encoding: .utf8)
        }
    }

    func testEveryPaletteMatchesTheGoldenRecords() throws {
        var texts: [String: String] = [:]
        for item in Self.records() {
            XCTAssertNil(texts[item.id], "duplicate record \(item.id)")
            texts[item.id] = Self.record(item.palette)
        }
        texts["themes"] = Self.themeTable()
        texts["system.static"] = Self.systemStaticRecord()
        let digests = texts.mapValues(Self.digest)
        let environment = ProcessInfo.processInfo.environment
        if let directory = environment["PALETTE_GOLDEN_DUMP"] {
            try Self.dump(texts, to: directory)
        }
        if environment["PALETTE_GOLDEN_RECORD"] == "1" {
            let data = try JSONSerialization.data(withJSONObject: digests, options: [.prettyPrinted, .sortedKeys])
            try data.write(to: Self.fixture)
            return
        }
        let expected = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: Self.fixture)) as? [String: String])
        XCTAssertEqual(Set(expected.keys), Set(digests.keys))
        let failures = digests.filter { expected[$0.key] != nil && expected[$0.key] != $0.value }
        if !failures.isEmpty {
            let directory = (NSTemporaryDirectory() as NSString).appendingPathComponent("palette-golden-actual")
            try Self.dump(texts.filter { failures[$0.key] != nil }, to: directory)
            for id in failures.keys.sorted() {
                XCTFail("\(id) differs from its golden record; the new text is in \(directory)")
            }
        }
    }

    private static let liveSystemKeys: Set<String> = [
        "background", "grayBackground", "link", "selectText", "accent", "accentIcon", "grayIcon", "redUI", "greenUI", "text", "grayText",
        "listGrayText", "listBackground", "chatBackground", "border", "accentSelect", "webPreviewActivity", "fileActivityBackground",
        "fileActivityForeground", "waveformForeground", "chatReplyTitle", "chatReplyTextEnabled", "chatReplyTextDisabled",
        "chatReplyTextDisabledBubble_outgoing", "groupPeerNameRed", "groupPeerNameBlue", "groupPeerNameGreen", "groupPeerNameOrange",
        "bubbleBorder_outgoing", "bubbleBackground_incoming", "bubbleBackgroundHighlight_incoming", "bubbleBackgroundHighlight_outgoing",
        "linkBubble_outgoing", "selectTextBubble_incoming", "selectTextBubble_outgoing", "linkBubble_incoming",
        "waveformForegroundBubble_outgoing", "fileActivityForegroundBubble_incoming", "fileActivityForegroundBubble_outgoing",
    ]

    static func systemStaticRecord() -> String {
        let palette = systemPalette
        var lines = ["meta \(palette.name) | dark \(palette.isDark) | tinted \(palette.tinted) | native \(palette.isNative) | parent \(palette.parent.rawValue) | wallpaper \(palette.wallpaper.toString) | copyright \(palette.copyright) | accents \(palette.accentList.count)"]
        for key in paletteGoldenKeys where !liveSystemKeys.contains(key.name) {
            lines.append("\(key.name) \(describe(palette[keyPath: key.path]))")
        }
        lines.append("named \(namedColors(palette).map(\.name))")
        let outgoing = "bubbleBackground_outgoing = \(palette.bubbleBackground_outgoing.map { $0.hexString.lowercased() }.joined(separator: ","))"
        lines.append("toString")
        lines.append(palette.toString.replacingOccurrences(of: outgoing, with: "bubbleBackground_outgoing = <live>"))
        lines.append("appearance \(palette.appearance)")
        lines.append("hasSubtleListSelection \(palette.hasSubtleListSelection)")
        lines.append("colorSignature \(palette.colorSignature)")
        return lines.joined(separator: "\n")
    }

    private let installed = Platform.current, headless = HeadlessPlatform()
    private var platform: HeadlessApplication { headless.application as! HeadlessApplication }
    override func setUp() {
        Platform.install(headless)
        platform.accentColor = (0.1, 0.2, 0.9, 1)
    }
    override func tearDown() { Platform.install(installed) }

    func testTheLiveSystemPaletteFollowsTheSystemColors() {
        guard #available(macOS 10.14, *) else { return }
        let first = paletteGoldenKeys.map { Self.describe(systemPalette[keyPath: $0.path]) }
        assertLivePalette(follows: PlatformColor(red: 0.1, green: 0.2, blue: 0.9, alpha: 1))
        platform.accentColor = (1, 0.85, 0.3, 0.75)
        assertLivePalette(follows: PlatformColor(red: 1, green: 0.85, blue: 0.3, alpha: 0.75))
        let accented = zip(paletteGoldenKeys, first).filter { Self.describe(systemPalette[keyPath: $0.path]) != $1 }.map(\.0)
        platform.accentColor = nil
        let stored = PaletteFile.builtin("system")
        for key in accented { XCTAssertEqual(Self.describe(systemPalette[keyPath: key.path]), Self.describe(stored[keyPath: key.path]), key.name) }
        XCTAssertEqual(accented.count, 15)
        XCTAssertEqual(systemPalette.bubbleBackground_outgoing, stored.bubbleBackground_outgoing)
    }

    private func assertLivePalette(follows accent: PlatformColor) {
        let palette = systemPalette
        let window = PlatformColor(0x323232)
        let secondary = PlatformColor(0xffffff, 0.55)
        let text = PlatformColor(0xffffff, 0.85)
        let control = PlatformColor(0x1E1E1E)
        let white = PlatformColor.white
        let onAccent = palette.onFillColor(accent)
        let expected: [String: PlatformColor] = [
            "background": PlatformColor(0x282828), "grayBackground": window, "link": accent, "selectText": accent.darker(), "accent": accent,
            "accentIcon": accent, "grayIcon": secondary, "redUI": PlatformColor(0xFF453A), "greenUI": PlatformColor(0x32D74B), "text": text,
            "grayText": secondary, "listGrayText": secondary.darker(amount: 0.1), "listBackground": control.darker(amount: 0.05),
            "chatBackground": control, "border": PlatformColor(0x3d3d3d), "accentSelect": accent.darker(amount: 0.2),
            "webPreviewActivity": accent, "fileActivityBackground": accent, "fileActivityForeground": onAccent,
            "waveformForeground": accent, "chatReplyTitle": accent, "chatReplyTextEnabled": text,
            "chatReplyTextDisabled": PlatformColor(0xffffff, 0.25), "chatReplyTextDisabledBubble_outgoing": white,
            "groupPeerNameRed": Platform.current.application.systemColor(.red, appearance: nil),
            "groupPeerNameBlue": Platform.current.application.systemColor(.blue, appearance: nil),
            "groupPeerNameGreen": Platform.current.application.systemColor(.green, appearance: nil),
            "groupPeerNameOrange": Platform.current.application.systemColor(.orange, appearance: nil),
            "bubbleBorder_outgoing": accent.darker(amount: 0.2), "bubbleBackground_incoming": window,
            "bubbleBackgroundHighlight_incoming": window.lighter(amount: 0.2), "bubbleBackgroundHighlight_outgoing": accent,
            "linkBubble_outgoing": white, "selectTextBubble_incoming": accent.darker(), "selectTextBubble_outgoing": PlatformColor(0x464646),
            "linkBubble_incoming": accent, "waveformForegroundBubble_outgoing": palette.grayIconBubble_outgoing,
            "fileActivityForegroundBubble_incoming": window, "fileActivityForegroundBubble_outgoing": accent,
        ]
        XCTAssertEqual(Set(expected.keys), Self.liveSystemKeys)
        for key in paletteGoldenKeys {
            if let color = expected[key.name] {
                XCTAssertEqual(Self.describe(palette[keyPath: key.path]), Self.describe(color), key.name)
            }
        }
        XCTAssertEqual(palette.bubbleBackground_outgoing.map(Self.describe), [Self.describe(accent.darker(amount: 0.2))])
        XCTAssertEqual(Self.describe(palette.underSelectedColor), Self.describe(onAccent))
        XCTAssertEqual(Self.describe(palette.elevatedBackground), Self.describe(PlatformColor(0x282828).blended(withFraction: 0.06, of: text)))
        XCTAssertEqual(Self.describe(palette.listSelectionText), Self.describe(onAccent))
        XCTAssertEqual(Self.describe(palette.listSelectionGrayText), Self.describe(onAccent))
        XCTAssertTrue(Self.namedColors(palette).isEmpty, "the live palette writes no colors to theme files or settings")
        XCTAssertTrue(palette.toString.contains("bubbleBackground_outgoing = \(accent.darker(amount: 0.2).hexString.lowercased())\n"))
    }

    func testLiveListSelectionBackgroundTracksAccentAndFallsBack() {
        guard #available(macOS 10.14, *) else { return }
        let live = systemPalette
        let first = PlatformColor(red: 0.1, green: 0.2, blue: 0.9, alpha: 1).darker(amount: 0.2)
        let snapshot = live.withUpdatedName(live.name)
        XCTAssertEqual(Self.describe(live.listSelectionBackground), Self.describe(first))
        XCTAssertEqual(Self.describe(snapshot.listSelectionBackground), Self.describe(first))

        platform.accentColor = (1, 0.85, 0.3, 0.75)
        let second = PlatformColor(red: 1, green: 0.85, blue: 0.3, alpha: 0.75).darker(amount: 0.2)
        XCTAssertNotEqual(Self.describe(first), Self.describe(second))
        XCTAssertEqual(Self.describe(live.listSelectionBackground), Self.describe(second))
        XCTAssertEqual(Self.describe(snapshot.listSelectionBackground), Self.describe(first))

        platform.accentColor = nil
        let stored = PaletteFile.builtin("system")
        XCTAssertEqual(Self.describe(live.listSelectionBackground), Self.describe(stored.listSelectionBackground))
    }

    func testSystemSnapshotsCopyTheLiveColors() {
        let live = systemPalette
        let snapshot = live.withUpdatedName(live.name)
        XCTAssertFalse(snapshot === live)
        for key in paletteGoldenKeys {
            XCTAssertEqual(Self.describe(snapshot[keyPath: key.path]), Self.describe(live[keyPath: key.path]), key.name)
        }
        XCTAssertEqual(snapshot.bubbleBackground_outgoing.map(Self.describe), live.bubbleBackground_outgoing.map(Self.describe))
        XCTAssertEqual(Self.namedColors(snapshot).count, paletteGoldenKeys.count + 3)
        XCTAssertTrue(snapshot.withoutAccentColor() === live)
        for accent in Self.extraAccents {
            XCTAssertEqual(Self.record(live.withAccentColor(accent.color)), Self.record(snapshot.withAccentColor(accent.color)), accent.name)
            XCTAssertEqual(Self.record(live.withAccentColor(accent.color, disableTint: true)), Self.record(snapshot.withAccentColor(accent.color, disableTint: true)), accent.name)
        }
        let fill = PlatformColor(rgb: 0x223344)
        XCTAssertEqual(Self.record(live.withMediaBubbleColors(fill: fill, text: .white, accent: fill)), Self.record(snapshot.withMediaBubbleColors(fill: fill, text: .white, accent: fill)))
        XCTAssertEqual(Self.record(live.withUpdatedWallpaper(.builtin)), Self.record(snapshot.withUpdatedWallpaper(.builtin)))
    }
}

extension TelegramBuiltinTheme {
    static let allCasesForTests: [TelegramBuiltinTheme] = [.day, .dayClassic, .dark, .nightAccent, .system, .monochrome, .monochromeDark]
}
