import ChatModeTypes
import Foundation
import LoomApp
import TelegramCore
import XCTest
@testable import ChatUI

final class ChatControllerInputsTests: XCTestCase {
    private let peerId = EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(5))

    private func channel(_ flags: TelegramChannelFlags, rights: TelegramChatAdminRightsFlags? = nil) -> TelegramChannel {
        makeChatTestChannel(id: peerId, title: "Channel", info: .group(.init(flags: [])), flags: flags, adminRights: rights.map(TelegramChatAdminRights.init(rights:)))
    }

    private func topics(_ peer: EngineRawPeer?, parent: EngineRawPeer? = nil, mode: ChatMode = .history, isOwnChat: Bool = false, hidesHistory: Bool = false, layout: LoomSplitState = .dual) -> ChatTopicSource {
        ChatTopicSource(peer: peer, parent: parent, mode: mode, isOwnChat: isOwnChat, hidesHistory: hidesHistory, layout: layout)
    }

    func testDirectMessageTopicsFollowTheRightsInTheParentChannel() {
        let messages = channel(.isMonoforum)
        XCTAssertNil(topics(messages, parent: channel([], rights: [.canPostMessages])).list)
        XCTAssertEqual(topics(messages, parent: channel([], rights: [.canManageDirect])).list, .savedChats)
        XCTAssertNil(topics(messages, parent: channel([], rights: [.canManageDirect]), hidesHistory: true).list)
    }

    func testForumTopicsAreListedOnlyWhileTheyAreSwitchedOnAndShownBesideTheHistory() {
        XCTAssertEqual(topics(channel([.isForum, .displayForumAsTabs])).list, .forum)
        XCTAssertEqual(topics(channel([.isForum, .displayForumAsSidebar])).list, .forum)
        XCTAssertEqual(topics(channel(.isForum), layout: .minimisize).list, .forum)
        XCTAssertNil(topics(channel(.isForum)).list)
        XCTAssertNil(topics(channel(.displayForumAsTabs)).list)
        XCTAssertNil(topics(nil).list)
    }

    func testBotAndSavedMessagesTopicsDecideWhetherAnEmptyListIsShown() {
        func bot(_ flags: BotUserInfoFlags) -> ChatTopicSource { topics(makeChatTestUser(id: peerId, firstName: "Bot", botInfo: BotUserInfo(flags: flags, inlinePlaceholder: nil))) }
        XCTAssertEqual([bot(.hasForum).keepsEmpty, bot(.hasForum).startsEmpty], [false, false])
        XCTAssertEqual([bot([.hasForum, .displayForumAsSidebar]).keepsEmpty, bot([.hasForum, .displayForumAsSidebar]).startsEmpty], [true, true])
        XCTAssertNil(bot([]).list)
        XCTAssertEqual(topics(nil, isOwnChat: true).list, .savedChats)
        XCTAssertFalse(topics(nil, isOwnChat: true).keepsEmpty)
        XCTAssertNil(topics(nil, mode: .scheduled, isOwnChat: true).list)
    }

    func testTheReadMarkOnlyMovesForwardAndWaitsUntilTheChatCanBeRead() {
        func index(_ id: Int32, _ namespace: EngineMessage.Id.Namespace = Namespaces.Message.Cloud) -> EngineMessage.Index {
            EngineMessage.Index(id: EngineMessage.Id(peerId: peerId, namespace: namespace, id: id), timestamp: id)
        }
        var mark = ChatReadMark()
        XCTAssertNil(mark.next(canRead: true, keepsReadState: true))
        mark.visible = index(7)
        XCTAssertNil(mark.next(canRead: false, keepsReadState: true))
        XCTAssertEqual(mark.next(canRead: true, keepsReadState: true), index(7))
        XCTAssertNil(mark.next(canRead: true, keepsReadState: true))
        mark.visible = index(5)
        XCTAssertNil(mark.next(canRead: true, keepsReadState: true))
        mark.visible = index(5, Namespaces.Message.Local)
        XCTAssertEqual(mark.next(canRead: true, keepsReadState: true), index(5, Namespaces.Message.Local))
        mark.visible = index(7)
        XCTAssertNil(mark.next(canRead: true, keepsReadState: false))
        XCTAssertEqual(mark.next(canRead: true, keepsReadState: true), index(7))
    }

    func testAdsWaitForPostsAndDistanceAndEachIsShownOnce() {
        func ad(_ id: UInt8) -> EngineMessage {
            let attribute = AdMessageAttribute(opaqueId: Data([id]), messageType: .sponsored, url: "", buttonText: "", sponsorInfo: nil, additionalInfo: nil, canReport: true, hasContentMedia: false, minDisplayDuration: nil, maxDisplayDuration: nil)
            return EngineMessage(makeChatTestMessage(stableId: 0, id: EngineMessage.Id(peerId: peerId, namespace: Namespaces.Message.Local, id: 0), timestamp: .max - 1, attributes: [attribute]))
        }
        var ads = ChatAds()
        func due(after ids: ClosedRange<Int32>, height: CGFloat) -> Int {
            ads.pass(ids.map { EngineMessage.Id(peerId: peerId, namespace: Namespaces.Message.Cloud, id: $0) }, rowHeight: height, viewHeight: 500)
        }
        func shown() -> [UInt8?] { ([ads.feed.fixed].compactMap { $0 } + ads.feed.inserted).map { $0._asMessage().adAttribute?.opaqueId.first } }

        XCTAssertEqual(due(after: 1 ... 9, height: 900), 0)
        ads.load([ad(1), ad(2), ad(3)], spacing: 2, viewHeight: 500)
        XCTAssertEqual(shown(), [1])
        XCTAssertEqual([due(after: 1 ... 1, height: 900), due(after: 1 ... 1, height: 900), due(after: 2 ... 2, height: 1)], [0, 0, 1])
        XCTAssertEqual([due(after: 3 ... 5, height: 100), due(after: 6 ... 6, height: 200), due(after: 7 ... 10, height: 250)], [0, 1, 2])
        ads.insert(at: 100)
        XCTAssertEqual(shown(), [2, 1])
        ads.drop(Data([2]))
        ads.insert(at: 200)
        ads.insert(at: 300)
        XCTAssertEqual(shown(), [2, 1, 3])
        XCTAssertEqual(ads.feed.inserted.map(\.timestamp), [100, 200])
        XCTAssertEqual(Set(ads.feed.inserted.map(\.stableId)).count, 2)
        ads.load([], spacing: nil, viewHeight: 500)
        XCTAssertEqual(shown(), [])
    }
}
