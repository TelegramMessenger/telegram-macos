@testable import ClientApp
import Foundation
import InAppSettings
import LoomCore
import SwiftSignalKit
import XCTest

final class ClientStickersTests: XCTestCase {
    func testStickersInstalledPreferencesPersistInPostboxAndHaveThumbnails() throws {
        let sample = try SampleApp(self)
        try sample.open("stickers", "Stickers and Emoji")
        XCTAssertEqual(sample.app.screens["settings"]?.value("selected").asString, "stickers")
        try sample.settle("sticker rows") { sample.shows("loopAnimatedStickers") && sample.shows("dynamicPackOrder") && sample.shows("pack-701") && sample.shows("pack-702") }

        let packs = sample.page?.value("packs").asList ?? []
        XCTAssertEqual(packs.count, 2)
        for pack in packs {
            let thumbnail = pack.fields?["thumbnail"]?.asString ?? ""
            XCTAssertTrue(thumbnail.hasPrefix(ClientMedia.prefix + "sticker-"))
        }

        try sample.tap("loopAnimatedStickers")
        try sample.settle("loop toggled") { sample.page?.value("data").fields?["loop"] == .bool(false) }

        try sample.tap("dynamicPackOrder")
        try sample.settle("dynamicOrder toggled") { sample.page?.value("data").fields?["dynamicOrder"] == .bool(false) }

        try sample.tap("remove-702")
        try sample.settle("confirm remove") { !sample.dialog.isEmpty }
        try sample.tap("dialog-ok")
        try sample.settle("pack 702 removed") { !sample.shows("pack-702") && sample.shows("pack-701") }

        let storedStickers = first(stickerSettings(postbox: sample.account.postbox))
        let storedAutoplay = first(autoplayMediaSettings(postbox: sample.account.postbox))
        XCTAssertEqual(storedStickers?.dynamicPackOrder, false)
        XCTAssertEqual(storedAutoplay?.loopAnimatedStickers, false)
    }

    func testArchivedTrendingAndCustomEmojiSubscreensPersistSuggestCustomEmoji() throws {
        let sample = try SampleApp(self)
        try sample.open("stickers", "Stickers and Emoji")
        try sample.settle("subscreen rows") { sample.shows("trending") && sample.shows("archived") && sample.shows("customEmoji") }

        try sample.open("trending", "Trending Stickers")
        try sample.settle("featured packs") { sample.shows("pack-901") && sample.shows("pack-701") }
        XCTAssertTrue((sample.page?.value("packs").asList?.first?.fields?["thumbnail"]?.asString ?? "").hasPrefix(ClientMedia.prefix + "sticker-"))
        try sample.back("Stickers and Emoji")

        try sample.open("archived", "Archived Stickers")
        try sample.settle("archived pack") { sample.shows("pack-951") }
        try sample.tap("remove-951")
        try sample.settle("confirm archive remove") { !sample.dialog.isEmpty }
        try sample.tap("dialog-ok")
        try sample.settle("archived removed") { !sample.shows("pack-951") }
        try sample.back("Stickers and Emoji")

        try sample.open("customEmoji", "Custom Emoji")
        try sample.settle("custom emoji packs") { sample.shows("pack-801") && sample.shows("pack-802") }
        try sample.tap("suggest")
        try sample.settle("suggest toggled") { sample.page?.value("suggest") == .bool(false) }

        let preferencesURL = URL(fileURLWithPath: sample.account.basePath).appendingPathComponent("client-stickers.json")
        XCTAssertFalse(ClientStickers.loadSuggestCustomEmoji(from: preferencesURL))
    }
}
