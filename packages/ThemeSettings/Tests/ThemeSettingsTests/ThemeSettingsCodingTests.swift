import XCTest
import Postbox
import TelegramCore
import ColorPalette
@testable import ThemeSettings

final class ThemeSettingsCodingTests: XCTestCase {
    func testLegacyPaletteKeysAndGradientPrecedence() throws {
        let stock = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(ColorPaletteNativeCodable(darkPalette))) as? [String: Any])
        var legacy = stock
        legacy["accentIcon"] = nil
        legacy["blueIcon"] = Int32(bitPattern: 0xff334455)
        legacy["bubbleBackground_outgoing"] = [Int32]()
        legacy["bubbleBackgroundTop_outgoing"] = Int32(bitPattern: 0xff112233)
        func decode() throws -> ColorPalette {
            let data = try JSONSerialization.data(withJSONObject: legacy)
            return try JSONDecoder().decode(ColorPaletteNativeCodable.self, from: data).value
        }
        XCTAssertEqual(try decode().accentIcon.hexString, "#334455")
        XCTAssertEqual(try decode().bubbleBackground_outgoing.map(\.hexString), ["#112233"])
        legacy["bubbleBackground_outgoing"] = [Int32(bitPattern: 0xff445566), Int32(bitPattern: 0xff778899)]
        legacy["blueIcon"] = "malformed"
        legacy["accentIcon"] = Int32(bitPattern: 0xff112233)
        XCTAssertEqual(try decode().accentIcon.hexString, "#112233")
        XCTAssertEqual(try decode().bubbleBackground_outgoing.map(\.hexString), ["#445566", "#778899"])
        legacy["accentIcon"] = nil
        XCTAssertThrowsError(try decode())
    }

    func testLegacyAccentStoredAsAHexString() throws {
        for (hex, argb) in [("#3e88f7", 0xff3e88f7), ("#3E88F7", 0xff3e88f7), ("#3e88f780", 0xff3e88f7)] as [(String, UInt32)] {
            let json = try JSONSerialization.data(withJSONObject: ["name": "nightAccent", "color": hex])
            let color = try JSONDecoder().decode(LocalAccentColor.self, from: json).color
            XCTAssertEqual(color.accent.argb, argb, hex)
            XCTAssertNil(color.messages, hex)
        }
        let malformed = try JSONSerialization.data(withJSONObject: ["name": "nightAccent", "color": "blue"])
        XCTAssertEqual(try JSONDecoder().decode(LocalAccentColor.self, from: malformed).color, PaletteAccentColor(nightAccentPalette.basicAccent))
    }

    func testPatternWallpaperLinkKeepsItsColorAndAlpha() {
        let file = TelegramMediaFile(fileId: MediaId(namespace: 0, id: 1), partialReference: nil, resource: LocalFileMediaResource(fileId: 1), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "", size: nil, attributes: [], alternativeRepresentations: [])
        func link(_ color: UInt32) -> PaletteWallpaper {
            let settings = WallpaperSettings(colors: [color], intensity: 40)
            return ThemeWallpaper(wallpaper: .file(slug: "slug", file: file, settings: settings, isPattern: true, gift: nil), associated: nil).paletteWallpaper
        }
        XCTAssertEqual(link(0xff0a0b0c), .url("https://t.me/bg/slug?bg_color=0a0b0c&intensity=40"))
        XCTAssertEqual(link(0x800a0b0c), .url("https://t.me/bg/slug?bg_color=0a0b0c:0.50&intensity=40"))
        XCTAssertEqual(link(0x0a0b0c), .url("https://t.me/bg/slug?bg_color=0a0b0c:0.00&intensity=40"))
    }

    private func roundTrip(_ settings: ThemePaletteSettings) -> ThemePaletteSettings? {
        return PreferencesEntry(settings)?.get(ThemePaletteSettings.self)
    }

    func testFilterAndFontSurviveThePostboxEncoder() {
        let filters: [ContentFilter] = [.none, .monochrome, ContentFilter(saturation: 0.35, tint: 0xFF8000)]
        for filter in filters {
            for family in ThemeFontFamily.allCases {
                let settings = ThemePaletteSettings.defaultTheme.withUpdatedContentFilter(filter).withUpdatedFontFamily(family)
                let decoded = roundTrip(settings)
                XCTAssertEqual(decoded?.contentFilter, filter)
                XCTAssertEqual(decoded?.fontFamily, family)
            }
        }
    }

    func testEqualityCoversFilterAndFont() {
        let base = ThemePaletteSettings.defaultTheme
        XCTAssertTrue(base == ThemePaletteSettings.defaultTheme)
        XCTAssertFalse(base == base.withUpdatedContentFilter(.monochrome))
        XCTAssertFalse(base == base.withUpdatedFontFamily(.serif))
    }

    func testOtherUpdatesKeepFilterAndFont() {
        let settings = ThemePaletteSettings.defaultTheme.withUpdatedContentFilter(.monochrome).withUpdatedFontFamily(.serif)
        let updated = settings.withUpdatedBubbled(true).withUpdatedFontSize(15).withUpdatedPalette(darkPalette)
        XCTAssertEqual(updated.contentFilter, .monochrome)
        XCTAssertEqual(updated.fontFamily, .serif)
        XCTAssertEqual(roundTrip(updated)?.contentFilter, .monochrome)
    }

    func testPersistedLegacyMenuFieldIsIgnored() throws {
        let settings = ThemePaletteSettings.defaultTheme
            .withUpdatedBubbled(true)
            .withUpdatedFontSize(15)
            .withUpdatedContentFilter(.monochrome)
            .withUpdatedFontFamily(.serif)
        let encoded = try JSONEncoder().encode(settings)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        XCTAssertNil(json["legacyMenu"])
        for value in [true, false] {
            json["legacyMenu"] = value
            let data = try JSONSerialization.data(withJSONObject: json)
            let decoded = try JSONDecoder().decode(ThemePaletteSettings.self, from: data)
            XCTAssertEqual(decoded, settings)
            XCTAssertEqual(roundTrip(decoded), settings)
        }
    }

    func testSettingsWithoutTheNewKeysDecodeToDefaultsAndTheLegacySwitchIsKept() throws {
        struct Key: CodingKey {
            var stringValue: String
            var intValue: Int? { nil }
            init?(stringValue: String) { self.stringValue = stringValue }
            init?(intValue: Int) { return nil }
        }
        struct Legacy: Encodable {
            let base: ThemePaletteSettings
            let enabled: Bool
            func encode(to encoder: Encoder) throws {
                try base.encode(to: encoder)
                var container = encoder.container(keyedBy: Key.self)
                try container.encode(enabled, forKey: Key(stringValue: "monochromeContent")!)
            }
        }
        let plain = PreferencesEntry(ThemePaletteSettings.defaultTheme)!.get(ThemePaletteSettings.self)!
        XCTAssertEqual(plain.contentFilter, .none)
        XCTAssertEqual(plain.fontFamily, .system)
        func legacy(_ enabled: Bool) throws -> ThemePaletteSettings {
            var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(Legacy(base: .defaultTheme, enabled: enabled))) as! [String: Any]
            json.removeValue(forKey: "contentFilter")
            json.removeValue(forKey: "fontFamily")
            return try JSONDecoder().decode(ThemePaletteSettings.self, from: JSONSerialization.data(withJSONObject: json))
        }
        XCTAssertEqual(try legacy(true).contentFilter, .monochrome)
        XCTAssertEqual(try legacy(false).contentFilter, ContentFilter.none)
        XCTAssertEqual(try legacy(true).fontFamily, .system)
    }
}
