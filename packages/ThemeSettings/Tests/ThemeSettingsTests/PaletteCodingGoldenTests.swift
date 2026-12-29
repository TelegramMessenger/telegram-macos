import Foundation
import Colors
import XCTest
import ColorPalette
import TelegramCore
@testable import PlatformServices
@testable import ThemeSettings

final class PaletteCodingGoldenTests: XCTestCase {
    private static let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("palette-coding-golden.json")

    private let installed = Platform.current
    override func setUpWithError() throws {
        let headless = HeadlessPlatform()
        try XCTUnwrap(headless.application as? HeadlessApplication).accentColor = (0, 122 / 255, 1, 1)
        Platform.install(headless)
    }
    override func tearDown() { Platform.install(installed) }

    private static func palettes() -> [(id: String, palette: ColorPalette)] {
        var result: [(id: String, palette: ColorPalette)] = []
        let gradient = PaletteAccentColor(PlatformColor(rgb: 0x6341b0), [PlatformColor(rgb: 0xf8ebe3), PlatformColor(rgb: 0x191931)])
        for palette in [whitePalette, nightAccentPalette, dayClassicPalette, darkPalette, monochromePalette, monochromeDarkPalette] {
            result.append((palette.name, palette))
            if let accent = palette.accentList.last {
                result.append(("\(palette.name).accent", palette.withAccentColor(accent)))
            }
            result.append(("\(palette.name).gradient", palette.withAccentColor(gradient).withUpdatedWallpaper(.color(PlatformColor(rgb: 0x123456)))))
            result.append(("\(palette.name).media", palette.withMediaBubbleColors(fill: PlatformColor(rgb: 0x223344), text: PlatformColor(rgb: 0xffffff), accent: PlatformColor(rgb: 0x88aaff))))
            let colors: [String: PlatformColor] = ["text": PlatformColor(rgb: 0x123456), "grayTransparent": PlatformColor(rgb: 0x445566, alpha: 0.2), "blueIcon": PlatformColor(rgb: 0x334455)]
            result.append(("\(palette.name).imported", makeThemePalette(
                isNative: false, isDark: palette.isDark, tinted: palette.tinted, name: "Imported", parent: palette.parent,
                wallpaper: nil, copyright: "Someone", accentList: [], outgoingColors: [], color: { colors[$0] }
            )))
        }
        result.append(("system.live", systemPalette))
        return result
    }

    private static func digest(_ data: Data) -> String {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in data {
            hash = (hash ^ UInt64(byte)) &* 0x100000001b3
        }
        return String(format: "%016llx", hash)
    }

    private static func json(_ palette: ColorPalette) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(ColorPaletteNativeCodable(palette))
    }

    func testPalettesEncodeAndDecodeAsBefore() throws {
        var digests: [String: String] = [:]
        var texts: [String: String] = [:]
        for item in Self.palettes() {
            let json = try Self.json(item.palette)
            texts["json.\(item.id)"] = String(decoding: json, as: UTF8.self)
            digests["json.\(item.id)"] = Self.digest(json)
            let entry = try XCTUnwrap(EnginePreferencesEntry(ThemePaletteSettings.defaultTheme.withUpdatedPalette(item.palette)))
            digests["postbox.\(item.id)"] = Self.digest(entry.data)
            let decoded = try JSONDecoder().decode(ColorPaletteNativeCodable.self, from: json).value
            let reencoded = try Self.json(decoded)
            texts["decoded.\(item.id)"] = String(decoding: reencoded, as: UTF8.self) + "\n" + decoded.toString
            digests["decoded.\(item.id)"] = Self.digest(reencoded + Data(decoded.toString.utf8))
            let stored = try XCTUnwrap(entry.get(ThemePaletteSettings.self))
            XCTAssertEqual(try Self.json(stored.palette), try Self.json(ThemePaletteSettings.defaultTheme.withUpdatedPalette(decoded).palette), item.id)
        }
        let environment = ProcessInfo.processInfo.environment
        if let directory = environment["PALETTE_GOLDEN_DUMP"] {
            try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
            for (id, text) in texts {
                try text.write(toFile: (directory as NSString).appendingPathComponent("coding.\(id).txt"), atomically: true, encoding: .utf8)
            }
        }
        if environment["PALETTE_GOLDEN_RECORD"] == "1" {
            try JSONSerialization.data(withJSONObject: digests, options: [.prettyPrinted, .sortedKeys]).write(to: Self.fixture)
            return
        }
        let expected = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: Self.fixture)) as? [String: String])
        XCTAssertEqual(Set(expected.keys), Set(digests.keys))
        for (id, digest) in digests.sorted(by: { $0.key < $1.key }) where expected[id] != nil {
            XCTAssertEqual(digest, expected[id], id)
        }
    }

    func testTheLivePaletteStoresNoColors() throws {
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Self.json(systemPalette)) as? [String: Any])
        XCTAssertEqual(Set(object.keys), ["isNative", "name", "copyright", "parent", "dark", "tinted", "pw", "accentList_1"])
    }
}
