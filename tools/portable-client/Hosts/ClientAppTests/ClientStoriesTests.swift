@testable import ClientApp
import Foundation
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest

final class ClientStoriesTests: SampleStoriesTests {
    private func placeholder(_ id: Int32) -> StoryItemsTableEntry? {
        CodableEntry(Stories.StoredItem.placeholder(Stories.Placeholder(id: id, timestamp: 1, expirationTimestamp: .max, isCloseFriends: false, isLiveItem: false)))
            .map { StoryItemsTableEntry(value: $0, id: id, expirationTimestamp: .max, isCloseFriends: false, isLiveStream: false) }
    }

    func testTheStripShowsTheOwnStoryFirstAndThenThePeopleWithNewOnes() throws {
        let run = try sample(), entries = try XCTUnwrap(run.stories?.entries)
        XCTAssertEqual(entries.map(\.title), ["My Story", "Mira", "Noor", "Ada", "Tomas"])
        XCTAssertEqual(entries.map(\.story.storyCount), [1, 3, 2, 1, 1])
        XCTAssertEqual(entries.map(\.story.unseenCount), [0, 2, 2, 1, 0])
        XCTAssertEqual(entries.map(\.story.hasUnseenCloseFriends), [false, false, false, true, false])
        XCTAssertTrue(entries[0].mine)
        let cards = try XCTUnwrap(run.app.app.screens["stories"]?.value("stories").asList).compactMap(\.fields)
        XCTAssertEqual(cards.map { $0["unseen"] }, [false, true, true, true, false])
        XCTAssertEqual(cards.map { $0["x"]?.asDouble }, [10, 70, 130, 190, 250])
        XCTAssertGreaterThan(try XCTUnwrap(run.app.area("chats")).minY, try XCTUnwrap(run.app.area("story-card-\(SampleStories.mira.toInt64())")).maxY)
    }

    func testTheStripStandsAsideForSearchTopicsAndTheArchive() throws {
        let run = try sample()
        run.app.app.main?.chats?.enter(.archive)
        try run.app.settle("no strip") { run.stories?.entries.isEmpty == true }
        try run.app.settle("no place for it") { run.app.app.window?.value("stories") == .null }
        run.app.app.main?.chats?.enter(.all)
        try run.app.settle("strip") { run.stories?.entries.count == 5 }
        run.app.app.show(["searching": true])
        run.app.draw(3)
        XCTAssertFalse(run.app.shows("story-card-\(SampleStories.mira.toInt64())"))
    }

    func testTheMenuHidesStoriesInTheArchiveAndBringsThemBack() throws {
        let run = try sample(), card = "story-card-\(SampleStories.tomas.toInt64())"
        try run.app.tap(card, button: 1)
        XCTAssertEqual(run.app.app.window?.value("menu").asList?.compactMap { $0.fields?["title"]?.asString }, ["Send Message", "View Profile", "Hide Stories"])
        try run.app.pick("Hide Stories")
        try run.app.settle("a shorter strip") { run.stories?.entries.map(\.title) == ["My Story", "Mira", "Noor", "Ada"] }
        XCTAssertEqual(run.app.app.window?.value("toast"), "Stories from Tomas were moved to the Archive.")
        run.app.app.main?.chats?.enter(.archive)
        try run.app.settle("the archive") { run.stories?.entries.map(\.title) == ["Tomas"] }
    }

    func testTheEngineLoadsSubscriptionsAndMissingStoriesFromTheServer() throws {
        let run = try sample(), account = run.app.account, engine = TelegramEngine(account: account)
        XCTAssertNotNil(account.filteredStorySubscriptionsContext)
        XCTAssertNotNil(account.hiddenStorySubscriptionsContext)
        run.change { transaction in
            var items = transaction.getStoryItems(peerId: SampleStories.mira)
            for id in [4, 5, 6] as [Int32] { if let entry = self.placeholder(id) { items.append(entry) } }
            transaction.setStoryItems(peerId: SampleStories.mira, items: items)
        }
        var asked: [[Int32]] = []
        let source = StoryContentSource(account: account, engine: engine, prefersHighQuality: .single(false), subscriptions: { engine.messages.storySubscriptions(isHidden: $0) },
                                        refresh: { peer, ids in
                                            XCTAssertEqual(peer, SampleStories.mira)
                                            asked.append(ids.sorted())
                                            return .complete()
                                        }, preload: { _ in .complete() })
        let content = StoryContentContextImpl(source: source, order: StorySubscriptionOrder(document: nil, fixedSubscriptionOrder: []), isHidden: false, focusedPeerId: SampleStories.mira, singlePeer: false)
        XCTAssertEqual(first(content.state, where: { $0.slice != nil })?.slice?.item.storyItem.id, 2)
        XCTAssertEqual(asked, [[4]])
        content.navigate(navigation: .item(.next))
        XCTAssertNotNil(first(content.state, where: { $0.slice?.item.storyItem.id == 3 }))
        XCTAssertEqual(asked.flatMap { $0 }.sorted(), [4, 5])
    }
}
