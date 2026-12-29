import XCTest
import InAppSettings
import ColorPalette
import PlatformServices
import TelegramCore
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

    func testAThemeKeepsItsColorAndGradientBackground() {
        func exported(_ wallpaper: Wallpaper) -> PaletteWallpaper {
            ThemeWallpaper(wallpaper: wallpaper, associated: nil).paletteWallpaper
        }
        XCTAssertEqual(exported(.color(0x0a1b2c)).toString, "#0A1B2C")
        XCTAssertEqual(exported(.gradient(nil, [0xff0a1b2c], nil)).toString, "#0A1B2C")
        XCTAssertEqual(exported(.gradient(nil, [0xff0a1b2c, 0x00112233], 45)), .url("https://t.me/bg/0a1b2c-112233?rotation=45"))
        XCTAssertEqual(exported(.gradient(nil, [1, 2, 3, 4], nil)), .url("https://t.me/bg/000001~000002~000003~000004"))
        XCTAssertEqual(exported(.gradient(nil, [], nil)), .none)
    }

    private let file = TelegramMediaFile(fileId: EngineMedia.Id(namespace: 0, id: 1), partialReference: nil,
                                         resource: LocalFileMediaResource(fileId: 1), previewRepresentations: [],
                                         videoThumbnails: [], immediateThumbnailData: nil, mimeType: "image/png",
                                         size: nil, attributes: [], alternativeRepresentations: [])

    private func cloudTheme(file: TelegramMediaFile? = nil) -> TelegramTheme {
        TelegramTheme(id: 7, accessHash: 1, slug: "cloud", emoticon: nil, title: "Cloud", file: file,
                      settings: nil, isCreator: false, isDefault: false, installCount: nil)
    }

    func testAThemeKeepsEveryColorOfItsPattern() {
        let settings = WallpaperSettings(blur: true, colors: [0x0a1b2c, 0x112233], intensity: 40, rotation: 90)
        let wallpaper = Wallpaper.file(slug: "pattern", file: file, settings: settings, isPattern: true, gift: nil)
        XCTAssertEqual(ThemeWallpaper(wallpaper: wallpaper, associated: nil).paletteWallpaper, .url("https://t.me/bg/pattern?mode=blur&bg_color=0a1b2c-112233&intensity=40&rotation=90"))
    }

    func testALocalThemeAndACloudThemeWithTheSameAccentKeepTheirOwnBackgrounds() {
        let cloud = cloudTheme()
        let base = ThemePaletteSettings.defaultTheme.withUpdatedPalette(dayClassicPalette.withAccentColor(PaletteAccentColor(PlatformColor(0xff5500))))
        let withCloud = base.withUpdatedCloudTheme(cloud).updateWallpaper { $0.with(\.wallpaper, .color(1)) }.saveDefaultWallpaper()
        let withBoth = withCloud.withUpdatedCloudTheme(nil).updateWallpaper { $0.with(\.wallpaper, .color(2)) }.saveDefaultWallpaper()
        XCTAssertEqual(withBoth.installDefaultWallpaper().wallpaper.wallpaper, .color(2))
        XCTAssertEqual(withBoth.withUpdatedCloudTheme(cloud).installDefaultWallpaper().wallpaper.wallpaper, .color(1))
    }

    func testColorsAndStyleChangeTheLookButASizeOrABackgroundDoesNot() {
        let cloud = cloudTheme()
        let day = ThemePaletteSettings.defaultTheme.withUpdatedPalette(dayClassicPalette), accent = dayClassicPalette.withAccentColor(PaletteAccentColor(PlatformColor(0xff5500)))
        for next in [day.withUpdatedPalette(nightAccentPalette), day.withUpdatedPalette(accent), day.withUpdatedBubbled(!day.bubbled), day.withUpdatedCloudTheme(cloud),
                     day.withUpdatedContentFilter(.monochrome), day.withUpdatedFontFamily(.rounded), day.withUpdatedFontSize(20).withUpdatedPalette(nightAccentPalette)] {
            XCTAssertTrue(next.changesLook(from: day))
            XCTAssertTrue(day.changesLook(from: next))
        }
        for next in [day, day.withUpdatedFontSize(20), day.withUpdatedFontSize(20).withUpdatedPalette(accent), day.updateWallpaper { $0.with(\.wallpaper, .color(1)) }] {
            XCTAssertFalse(next.changesLook(from: day))
        }
    }

    private func roundTrip<T: Codable>(_ settings: T) -> T? {
        return EnginePreferencesEntry(settings)?.get(T.self)
    }

    func testOptionalObjectsKeepExplicitNullAndStoredBytes() throws {
        for present in [false, true] {
            let cloud = present ? cloudTheme() : nil
            let wallpaper = AssociatedWallpaper(cloud: present ? .color(0x123456) : nil, wallpaper: .color(0x654321))
            func check<T: Codable>(_ value: T, _ keys: [String]) throws {
                let json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) as? [String: Any])
                for key in keys {
                    XCTAssertTrue(present ? json[key] is [String: Any] : json[key] is NSNull, key)
                }
                XCTAssertEqual(EnginePreferencesEntry(try XCTUnwrap(roundTrip(value))), EnginePreferencesEntry(value))
            }
            try check(wallpaper, ["c"])
            try check(ThemeWallpaper(wallpaper: .color(1), associated: present ? wallpaper : nil), ["aw"])
            try check(DefaultTheme(local: .dayClassic, cloud: cloud.map { DefaultCloudTheme(cloud: $0, palette: dayClassicPalette, wallpaper: wallpaper) }), ["dc"])
            try check(LocalWallapper(name: .dayClassic, accentColor: 0x123456, wallpaper: wallpaper, associated: present ? wallpaper : nil, cloud: cloud), ["cloud", "as"])
            try check(LocalAccentColor(name: .dayClassic, color: PaletteAccentColor(PlatformColor(0xff5500)), cloud: cloud), ["cloud"])
            try check(ThemePaletteSettings.defaultTheme.withUpdatedCloudTheme(cloud), ["cloudTheme"])
        }
    }

    func testAnEmojiBackgroundIsReadBack() {
        XCTAssertEqual(roundTrip(ThemeWallpaper(wallpaper: .emoticon("🎨")))?.wallpaper, .emoticon("🎨"))
    }

    func testChangingTheBlurKeepsTheOtherSettingsOfABackground() {
        let settings = WallpaperSettings(motion: true, colors: [1, 2], intensity: 40, rotation: 90, emoticon: "🎨")
        let image = Wallpaper.image([], settings: settings), blurred = image.withUpdatedBlurrred(true)
        XCTAssertTrue(blurred.isBlurred)
        XCTAssertEqual(blurred.settings.emoticon, "🎨")
        XCTAssertFalse(image.isBlurred)
        XCTAssertEqual(blurred.withUpdatedBlurrred(false), image)
        for plain in [Wallpaper.none, .builtin, .color(1), .gradient(nil, [1, 2], 45), .emoticon("🎨")] {
            XCTAssertEqual(plain.withUpdatedBlurrred(true).withUpdatedSettings(settings), plain)
            XCTAssertFalse(plain.isBlurred)
        }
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

    func testThemeEntryIsReusedUntilASavedAccentChanges() throws {
        var nightTheme: DefaultTheme?
        XCTAssertNil(ThemePaletteSettings.updatedEntry(nil, nightTheme: &nightTheme) { $0 })
        let entry = try XCTUnwrap(EnginePreferencesEntry(ThemePaletteSettings.defaultTheme.withUpdatedFontSize(16)))
        XCTAssertIdentical(ThemePaletteSettings.updatedEntry(entry, nightTheme: &nightTheme) { $0.withUpdatedFontSize(16) }, entry)
        let accent = PaletteAccentColor(PlatformColor(0xff5500))
        let changed = ThemePaletteSettings.updatedEntry(entry, nightTheme: &nightTheme) { $0.saveDefaultAccent(color: accent) }
        XCTAssertNotIdentical(changed, entry)
        XCTAssertEqual(changed?.get(ThemePaletteSettings.self)?.accents.first?.color, accent)
        XCTAssertNil(nightTheme)
    }

    func testMatchingCloudFileDoesNotHideAChangedLocalWallpaper() {
        let cloud = TelegramWallpaper.emoticonWallpaper(emoticon: "🌙")
        func settings(_ wallpaper: Wallpaper) -> ThemePaletteSettings {
            let associated = AssociatedWallpaper(cloud: cloud, wallpaper: wallpaper)
            return ThemePaletteSettings.defaultTheme.updateWallpaper { $0.with(\.associated, associated) }
        }
        XCTAssertNotEqual(settings(.builtin), settings(.none))
    }

    private func photo(_ file: TelegramMediaFile) -> Wallpaper {
        .file(slug: "photo", file: file, settings: WallpaperSettings(), isPattern: false, gift: nil)
    }

    func testNewCropOfTheSameWallpaperChangesFileEquality() {
        let crop = photo(file.withUpdatedResource(LocalFileMediaResource(fileId: 2)))
        XCTAssertTrue(photo(file).isSemanticallyEqual(to: crop))
        XCTAssertNotEqual(photo(file), crop)
    }

    private func cloudFile(_ reference: UInt8) -> TelegramMediaFile {
        let resource = CloudDocumentMediaResource(datacenterId: 1, fileId: 1, accessHash: 1, size: nil,
                                                   fileReference: Data([reference]), fileName: nil)
        return file.withUpdatedResource(resource)
    }

    private func stored(_ current: ThemePaletteSettings, _ change: (ThemePaletteSettings) -> ThemePaletteSettings) throws -> ThemePaletteSettings {
        initializeAccountManagement()
        var nightTheme: DefaultTheme?
        let entry = ThemePaletteSettings.updatedEntry(EnginePreferencesEntry(current), nightTheme: &nightTheme, change)
        return try XCTUnwrap(entry?.get(ThemePaletteSettings.self))
    }

    func testReapplyingCloudThemeStoresRefreshedFileReference() throws {
        let current = ThemePaletteSettings.defaultTheme.withUpdatedCloudTheme(cloudTheme(file: cloudFile(1)))
        let saved = try stored(current) { $0.withUpdatedCloudTheme(cloudTheme(file: cloudFile(2))) }
        XCTAssertEqual((saved.cloudTheme?.file?.resource as? CloudDocumentMediaResource)?.fileReference, Data([2]))
    }

    func testReapplyingAnAlreadyRefreshedThemeUpdatesTheSavedPreset() throws {
        let old = cloudTheme(file: cloudFile(1)), fresh = cloudTheme(file: cloudFile(2))
        for palette in [dayClassicPalette, nightAccentPalette] {
            let current = ThemePaletteSettings.defaultTheme.selectingCloudTheme(old, palette: palette, wallpaper: .init())
                .withUpdatedCloudTheme(fresh)
            let saved = try stored(current) { $0.selectingCloudTheme(fresh, palette: $0.palette, wallpaper: .init()) }
            let restored = saved.withUpdatedToDefault(dark: palette.isDark)
            XCTAssertEqual((restored.cloudTheme?.file?.resource as? CloudDocumentMediaResource)?.fileReference, Data([2]))
        }
    }

    func testWallpaperReferenceChangesStorageButKeepsTheSameBackground() throws {
        let old = photo(cloudFile(1)), fresh = photo(cloudFile(2))
        XCTAssertEqual(old, fresh)
        let current = ThemePaletteSettings.defaultTheme.updateWallpaper { $0.with(\.wallpaper, old) }
        let saved = try stored(current) { $0.updateWallpaper { $0.with(\.wallpaper, fresh) } }
        guard case let .file(_, file, _, _, _) = saved.wallpaper.wallpaper else { return XCTFail() }
        XCTAssertEqual((file.resource as? CloudDocumentMediaResource)?.fileReference, Data([2]))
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
        let plain = EnginePreferencesEntry(ThemePaletteSettings.defaultTheme)!.get(ThemePaletteSettings.self)!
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

    func testANightModeUpdateStartsWithTheDefaultAndKeepsTheOtherParts() {
        initializeAccountManagement()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { AccountManager<TelegramAccountManagerTypes>.sharedQueue.sync { try? FileManager.default.removeItem(at: folder) } }
        let accounts = AccountManager<TelegramAccountManagerTypes>(basePath: folder.path, isTemporary: true, isReadOnly: false, useCaches: true, removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { value, _ in value }, finishInitialization: {}))
        let initial = AutoNightThemePreferences.defaultSettings
        let night = initial.with(\.schedule, .timeSensitive(from: 21, to: 8))
        let steps: [((AutoNightThemePreferences) -> AutoNightThemePreferences, AutoNightThemePreferences)] = [
            ({ $0 }, initial), ({ $0.with(\.schedule, night.schedule) }, night), ({ $0.with(\.systemBased, false) }, night.with(\.systemBased, false)),
        ]
        for (change, expected) in steps {
            _ = updateAutoNightSettingsInteractively(accountManager: accounts, change).start()
            let read = expectation(description: "read")
            var stored: EnginePreferencesEntry?
            let request = accounts.transaction { $0.getSharedData(ApplicationSharedPreferencesKeys.autoNight) }.start(next: { stored = $0 }, completed: { read.fulfill() })
            wait(for: [read], timeout: 10)
            request.dispose()
            XCTAssertEqual(stored, EnginePreferencesEntry(expected))
        }
    }
}
