@testable import ClientApp
import Foundation
import LoomCore
import XCTest

final class ClientPreferencesTests: XCTestCase {
    func testStoredPreferencesRoundTripAndRTLDetection() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("client-prefs-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("client-preferences.json")

        let expected = ClientPreferences.Stored(
            powerSaving: true,
            lowBattery: 40,
            liquidGlass: true,
            powerKeys: ["video", "blur"],
            translateChats: true,
            rightToLeftInterface: false,
            ignoredCodes: ["de", "fr"]
        )
        ClientPreferences.save(expected, to: file)
        XCTAssertEqual(ClientPreferences.load(from: file), expected)
        XCTAssertTrue(ClientPreferences.isRightToLeft(["ar"]))
        XCTAssertTrue(ClientPreferences.isRightToLeft(["he-IL"]))
        XCTAssertTrue(ClientPreferences.isRightToLeft(["fa"]))
        XCTAssertFalse(ClientPreferences.isRightToLeft(["de", "en"]))
        XCTAssertGreaterThan(Translate.codes.count, 90)
    }

    func testPowerSavingScreenTogglesAndPersistsSettings() throws {
        let sample = try SampleApp(self)
        sample.app.main?.pages.section("power")
        try sample.settle("power screen") { sample.title == "Power Saving" && sample.shows("enabled") && sample.shows("video") && sample.shows("gif") }

        try sample.tap("video")
        try sample.settle("video added") { sample.page?.value("keys").asList?.compactMap(\.asString) == ["video"] }

        try sample.tap("gif")
        try sample.settle("gif added") { sample.page?.value("keys").asList?.compactMap(\.asString) == ["video", "gif"] }

        try sample.tap("enabled")
        try sample.settle("saving enabled") { sample.page?.value("saving") == .bool(true) }

        let persisted = ClientPreferences.load(from: URL(fileURLWithPath: sample.account.basePath).appendingPathComponent("client-preferences.json"))
        XCTAssertTrue(persisted.powerSaving)
        XCTAssertEqual(persisted.powerKeys, ["video", "gif"])
    }

    func testLanguageScreenSwitchesPacksAndTogglesRTL() throws {
        let sample = try SampleApp(self)
        try sample.open("language", "Language")
        XCTAssertEqual(sample.app.screens["settings"]?.value("selected").asString, "language")
        try sample.settle("language packs") { sample.shows("pack.en") && sample.shows("pack.de") && sample.shows("pack.ar") }
        XCTAssertEqual(sample.page?.value("data").fields?["translationLanguages"]?.asList?.count, Translate.codes.count)

        try sample.tap("pack.de")
        try sample.settle("german applied") { sample.page?.value("data").fields?["current"] == .string("de") }
        try sample.settle("sidebar updated") { sample.app.screens["settings"]?.value("data").fields?["language"] == .string("Deutsch") }

        try sample.tap("pack.ar")
        try sample.settle("arabic applied") { sample.page?.value("data").fields?["current"] == .string("ar") && sample.shows("rightToLeft") }
        try sample.tap("rightToLeft")
        try sample.settle("rtl toggled") { sample.page?.value("data").fields?["rightToLeftInterface"] == .bool(false) }
    }
}
