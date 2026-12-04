import XCTest
import Postbox
import ColorPalette
@testable import ThemeSettings

final class ThemeSettingsCodingTests: XCTestCase {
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
