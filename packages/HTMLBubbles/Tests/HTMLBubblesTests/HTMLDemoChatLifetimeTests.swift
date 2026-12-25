import PlatformServices
import Postbox
import TelegramCore
import XCTest
@testable import HTMLBubbles

final class HTMLDemoChatLifetimeTests: WidgetTestCase {
    override class func setUp() {
        super.setUp()
        DemoFixtures.install()
    }

    private let peerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(987654))

    func testClosedGalleriesReleaseAllStatesWhileChatListCacheRemainsAlive() throws {
        let cache = HTMLDemoChatCache()
        for id in ["html-all-widgets", "html-all-widgets-webkit"] {
            let chat = try XCTUnwrap(HTMLDemoCatalog.chat(id))
            weak var closed: HTMLDemoChatContents?
            var released: [DemoFixtures.Weak<HTMLBubbleState>] = []
            autoreleasepool {
                let contents = cache.contents(chat: chat, accountPeerId: peerId)
                closed = contents
                released = DemoFixtures.states(contents).map(DemoFixtures.Weak.init)
                XCTAssertEqual(released.count, HTMLDemoCatalog.widgetFiles(.allWidgets).count)
                XCTAssertFalse(released.isEmpty)
            }
            pump(2) { closed == nil && released.allSatisfy { $0.value == nil } }
            withExtendedLifetime(cache) {
                XCTAssertNil(closed, id)
                XCTAssertTrue(released.allSatisfy { $0.value == nil }, id)
            }
        }
    }

    func testGallerySharesOpenContentsAndReopensWithTheSameCorpus() throws {
        let cache = HTMLDemoChatCache()
        for id in ["html-all-widgets", "html-all-widgets-webkit"] {
            let chat = try XCTUnwrap(HTMLDemoCatalog.chat(id))
            var first: HTMLDemoChatContents? = cache.contents(chat: chat, accountPeerId: peerId)
            let previous = DemoFixtures.Weak(try XCTUnwrap(first))
            var sources: [String] = []
            autoreleasepool {
                let second = cache.contents(chat: chat, accountPeerId: peerId)
                XCTAssertTrue(first === second)
                sources = DemoFixtures.states(second).map { $0.source }
                first = nil
                XCTAssertTrue(previous.value === second)
            }
            XCTAssertNil(previous.value)
            let reopened = cache.contents(chat: chat, accountPeerId: peerId)
            XCTAssertEqual(DemoFixtures.states(reopened).map { $0.source }, sources)
            XCTAssertTrue(DemoFixtures.states(reopened).allSatisfy { $0.engine == chat.engine })
        }
    }

    func testConversationAndGameHistorySurviveClosingWithoutCrossingAccounts() throws {
        let cache = HTMLDemoChatCache()
        let otherPeerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(987655))
        for preset in [HTMLDemoPreset.voxelClash] {
            let chat = HTMLDemoChat(id: "lifetime-\(String(describing: preset))", title: "Lifetime", status: "", peer: HTMLDemoCatalog.makeUser(id: peerId, name: "Demo", isBot: true), engine: .twidget, preset: preset)
            weak var previous: HTMLDemoChatContents?
            var previousStates: [DemoFixtures.Weak<HTMLBubbleState>] = []
            autoreleasepool {
                let contents = cache.contents(chat: chat, accountPeerId: peerId)
                previous = contents
                previousStates = DemoFixtures.states(contents).map(DemoFixtures.Weak.init)
            }
            XCTAssertNotNil(previous)
            XCTAssertFalse(previousStates.isEmpty)
            XCTAssertTrue(previousStates.allSatisfy { $0.value != nil })
            XCTAssertTrue(cache.contents(chat: chat, accountPeerId: peerId) === previous)
            XCTAssertFalse(cache.contents(chat: chat, accountPeerId: otherPeerId) === previous)
        }
    }

    func testWebKitComparisonChatUsesTheSameCorpusAndSeparateIdentity() throws {
        let native = try XCTUnwrap(HTMLDemoCatalog.chat("html-all-widgets"))
        let webKit = try XCTUnwrap(HTMLDemoCatalog.chat("html-all-widgets-webkit"))
        XCTAssertNotEqual(native.id, webKit.id)
        XCTAssertNotEqual(native.peer.id, webKit.peer.id)
        XCTAssertEqual(native.status, webKit.status)
        var sources: [[String]] = []
        for chat in [native, webKit] {
            let contents = HTMLDemoChatContents(chat: chat, accountPeerId: peerId)
            let states = DemoFixtures.states(contents)
            XCTAssertFalse(states.isEmpty)
            XCTAssertTrue(states.allSatisfy { $0.engine == chat.engine })
            sources.append(states.map { $0.source })
        }
        XCTAssertEqual(sources[0], sources[1])
    }
}
