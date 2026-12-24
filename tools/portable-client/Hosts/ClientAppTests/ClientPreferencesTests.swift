@testable import ClientApp
import Foundation
import InAppSettings
import LoomCore
import LoomTelegramAPI
import XCTest

final class ClientPreferencesTests: XCTestCase {
    func testPowerSavingScreenTogglesAndPersistsSettings() throws {
        let sample = try SampleApp(self)
        sample.app.main?.pages.section("power")
        try sample.settle("power screen") { sample.title == "Power Saving" && sample.shows("enabled") && sample.shows("video") && sample.shows("gif") }

        let keys = LiteMode.allKeys.map(\.rawValue)
        XCTAssertEqual(sample.page?.value("keys").asList?.compactMap(\.asString), keys)
        try sample.tap("video")
        try sample.settle("video off") { sample.page?.value("keys").asList?.compactMap(\.asString) == Array(keys.dropFirst()) }

        try sample.tap("gif")
        try sample.settle("gif off") { sample.page?.value("keys").asList?.compactMap(\.asString) == Array(keys.dropFirst(2)) }

        try sample.tap("enabled")
        try sample.settle("saving enabled") { sample.page?.value("saving") == .bool(true) }

        let persisted = try XCTUnwrap(first(baseAppSettings(accountManager: sample.app.session.manager)))
        XCTAssertTrue(persisted.liteMode.enabled)
        XCTAssertEqual(persisted.liteMode.keys.map(\.rawValue), Array(keys.dropFirst(2)))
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
        defer { FastSettings.rightToLeftInterfaceEnabled = true }
        try sample.settle("rtl toggled") { sample.page?.value("data").fields?["rightToLeftInterface"] == .bool(false) }

        sample.app.main?.pages.account.perform(try XCTUnwrap(LoomActionRequest(.removeLanguage, ["en-sample"])), LoomCall { _, _ in })
        try sample.settle("saved pack removed") { !sample.shows("pack.en-sample") }
    }
}
