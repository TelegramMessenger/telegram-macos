@testable import ClientApp
import Foundation
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest

final class ClientSearchTests: XCTestCase {
    private func search(_ text: String) throws -> SampleApp {
        let sample = try SampleApp(self)
        try sample.tap("settings-close")
        try sample.tap("search")
        try sample.settle("search") { sample.shows("search-tabs") }
        sample.type(text)
        return sample
    }

    private func found(_ sample: SampleApp) -> [String] {
        var texts: [String] = []
        sample.app.screens["search"]?.root.forEachDescendant { if $0.kind == .text { texts.append($0.style.text) } }
        return texts
    }

    func testTheColumnIsTheAppsTabsAndResultsWithoutFilterChips() throws {
        let sample = try search("the")
        try sample.settle("results") { found(sample).contains { $0.hasPrefix("Morning!") } }
        XCTAssertFalse(sample.shows("filters"))
        XCTAssertFalse(sample.shows("filter.chat"))
    }

    func testTheArrowOnAFoundChatSearchesOnlyThereAndShowsBothSides() throws {
        let sample = try search("mira")
        try sample.settle("chat") { found(sample).contains("Mira Lindqvist") }
        let mira = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(2)).toInt64()
        XCTAssertEqual(sample.app.screens["search"]?.emitted?("control", [.string("peer.\(mira)")]), true)
        try sample.settle("cleared") { sample.app.window?.value("search").asString == "" }
        sample.type("the")
        try sample.settle("messages") { found(sample).contains { $0.hasPrefix("Yes. This list") } && found(sample).contains { $0.hasPrefix("Morning!") } && !found(sample).contains("Looks right to me") }
    }

    private func tabs(_ sample: SampleApp) -> [String] {
        (sample.app.screens["search-tabs"]?.value("tabs").asList ?? []).compactMap { $0.fields?["title"]?.asString }
    }

    private func select(_ tab: ClientSearchTab, _ sample: SampleApp) { _ = sample.app.screens["search-tabs"]?.emitted?("selectTab", [.string(tab.rawValue)]) }

    private func press(_ row: String, _ name: String, _ sample: SampleApp) { _ = sample.app.screens["search"]?.emitted?(name, [.string(row)]) }

    private func rewrite(_ text: String, _ sample: SampleApp) { _ = sample.app.window?.emitted?("found", [.string(text)]) }

    func testChannelsAndAppsAreListedAndSearched() throws {
        let sample = try search("")
        try sample.settle("tabs") { tabs(sample).starts(with: ["Chats", "Channels", "Apps", "Posts"]) }
        select(.channels, sample)
        try sample.settle("channels") { found(sample).contains("Cloud Diary") && found(sample).contains("Harbour Log") }
        XCTAssertFalse(found(sample).contains("Kite Club"))
        XCTAssertEqual((first(sample.account.postbox.transaction { $0.getPeer(ClientSample.forum.id) }) as? TelegramChannel)?.title, "Layout Forum")
        select(.apps, sample)
        try sample.settle("apps") { found(sample).contains("Tide Table") && found(sample).contains("Tile Garden") }
        XCTAssertFalse(found(sample).contains("Cloud Diary"))
        press("disclaimer", "disclaimer", sample)
        try sample.settle("which apps are listed") { sample.dialog.contains("daily revenue") && !sample.dialog.contains("](") && !sample.dialog.contains("**") }
        _ = sample.app.window?.emitted?("answered", ["ok"])
        try sample.settle("the answer") { sample.dialog.isEmpty }
        select(.channels, sample)
        rewrite("cloud", sample)
        try sample.settle("matching channel") { found(sample).contains("Cloud Diary") && !found(sample).contains("Harbour Log") }
    }

    func testPublicPostsFollowAHashtag() throws {
        let sample = try search("")
        XCTAssertFalse(tabs(sample).contains("Public Posts"))
        rewrite("#clouds", sample)
        try sample.settle("tab") { tabs(sample).contains("Public Posts") }
        select(.publicPosts, sample)
        try sample.settle("post") { found(sample).contains { $0.contains("#clouds") } }
        rewrite("clouds", sample)
        try sample.settle("chats") { !tabs(sample).contains("Public Posts") }
    }

    func testPostsWaitForThePress() throws {
        let sample = try search("")
        select(.posts, sample)
        rewrite("stratus", sample)
        try sample.settle("offer") { found(sample).contains { $0.contains("stratus") } }
        sample.draw(10)
        XCTAssertFalse(found(sample).contains { $0.contains("Mostly") })
        press("empty.globalPosts", "approve", sample)
        try sample.settle("post") { found(sample).contains { $0.contains("Mostly stratus") } }
        rewrite("stratu", sample)
        try sample.settle("new offer") { !found(sample).contains { $0.contains("Mostly") } }
    }

    func testDownloadsShowWhatIsStillThere() throws {
        let sample = try search(""), postbox = sample.account.postbox
        XCTAssertFalse(tabs(sample).contains("Downloads"))
        let message = try XCTUnwrap(first(postbox.transaction { transaction -> Message? in
            var found: Message?
            transaction.withAllMessages(peerId: ClientSampleChannels.diary.id, namespace: Namespaces.Message.Cloud) { message in
                if message.media.contains(where: { ($0 as? TelegramMediaFile)?.fileName == "clouds-by-shape.pdf" }) { found = message }
                return found == nil
            }
            return found
        }) ?? nil)
        let file = try XCTUnwrap(message.media.first as? TelegramMediaFile)
        postbox.mediaBox.storeResourceData(file.resource.id, data: Data(repeating: 7, count: Int(file.size ?? 1)), synchronous: true)
        _ = first(addRecentDownloadItem(postbox: postbox, item: RecentDownloadItem(messageId: message.id, resourceId: file.resource.id.stringRepresentation, timestamp: 1, isSeen: true)) |> map { _ in true } |> then(.single(true)))
        try sample.settle("tab") { tabs(sample).contains("Downloads") }
        select(.downloads, sample)
        try sample.settle("file") { found(sample).contains { $0.contains("clouds-by-shape.pdf") } }
        rewrite("nothing", sample)
        try sample.settle("no match") { !found(sample).contains { $0.contains("clouds-by-shape.pdf") } }
        rewrite("shape", sample)
        try sample.settle("match") { found(sample).contains { $0.contains("clouds-by-shape.pdf") } }
        _ = postbox.mediaBox.removeCachedResources([file.resource.id], force: true, notify: true).start()
        try sample.settle("gone") { !tabs(sample).contains("Downloads") }
    }
}
