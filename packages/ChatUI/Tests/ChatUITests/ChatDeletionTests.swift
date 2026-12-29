import ChatModeTypes
import InputDataUI
import LoomCore
@_spi(Testing) import TelegramCore
import XCTest
@testable import ChatUI

private struct Question: Equatable {
    let title, text: String, option: String?

    init(_ title: String, _ text: String = "", option: String? = nil) {
        self.title = title
        self.text = text
        self.option = option
    }

    static let onlyMe = Question("This action can't be undone", "Delete selected message?")
    static let offersEveryone = Question("Delete selected message?", option: "Delete for Everyone")
    static let everyone = Question("This action can't be undone", "Are you sure you want to delete this message for everyone?")
    static let bothForEveryone = Question("This action can't be undone", "Are you sure you want to delete these messages for everyone?")
    static let starsAreLost = Question("Stars Will Be Lost", "You won't receive Stars for this post if you delete it now. The post must remain visible for at least 24 hours after publication.")
}

extension ChatHistoryMediaModeTests {
    func testDeletingAsksOnlyWhatIsTrueForTheChosenMessages() throws {
        let chat = try makeChat(), now = chat.context.timestamp, provider = LoomAsk.presentProvider
        chat.context.limitConfiguration.maxMessageRevokeInterval = LimitsConfiguration.timeIntervalForever
        applyMacEnglishStrings()
        var questions: [Question] = [], answers: [(Bool) -> Void] = []
        LoomAsk.presentProvider = { _, spec, _, _, _, _, _, reply in
            guard case let .record(spec) = spec else { return }
            questions.append(Question(spec["title"]?.asString ?? "", spec["text"]?.asString ?? "", option: spec["option"]?.asString))
            answers.append { reply(LoomAsk.answer(button: "ok", checked: $0)) }
        }
        defer { LoomAsk.presentProvider = provider; applyMacEnglishStrings([:]) }

        let anna = makeChatTestUser(id: EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(20)), accessHash: .personal(5), firstName: "Anna")
        let me = makeChatTestUser(id: chat.context.peerId, firstName: "Me")
        func group(_ id: Int64, _ role: TelegramGroupRole) -> TelegramGroup {
            makeChatTestGroup(id: EnginePeer.Id(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(id)), title: "Club", participantCount: 3, role: role)
        }
        func channel(_ id: Int64, _ info: TelegramChannelInfo, _ rights: TelegramChatAdminRightsFlags?) -> TelegramChannel {
            makeChatTestChannel(id: EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(id)), accessHash: .personal(5), title: "Club", info: info, adminRights: rights.map(TelegramChatAdminRights.init(rights:)))
        }
        let member = group(30, .member), owned = group(31, .creator(rank: nil))
        let supergroup = channel(32, .group(.init(flags: [])), nil), posts = channel(33, .broadcast(.init(flags: [])), .canPostMessages)
        func message(_ id: Int32, in peer: EngineRawPeer, from author: EngineRawPeer, hours: Int32, namespace: Int32 = Namespaces.Message.Cloud, attributes: [EngineMessage.Attribute] = [], media: [EngineRawMedia] = []) -> EngineTestStoreMessage {
            EngineTestStoreMessage(id: EngineMessage.Id(peerId: peer.id, namespace: namespace, id: id), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: now - hours * 60 * 60, flags: author.id == me.id ? [] : .Incoming, tags: [],
                         globalTags: [], localTags: [], forwardInfo: nil, authorId: author.id, text: "Message \(id)", attributes: attributes, media: media)
        }
        func giveaway(until: Int32) -> TelegramMediaGiveaway {
            TelegramMediaGiveaway(flags: [], channelPeerIds: [posts.id], countries: [], quantity: 1, prize: .premium(months: 3), untilDate: until, prizeDescription: nil)
        }
        let scheduled = Namespaces.Message.ScheduledCloud, ephemeral = Namespaces.Message.EphemeralLocal, paid = PublishedSuggestedPostMessageAttribute(currency: .stars)
        chat.seed([anna, member, owned, supergroup, posts], [
            message(1, in: member, from: me, hours: 72), message(2, in: member, from: anna, hours: 1), message(3, in: member, from: me, hours: 1),
            message(1, in: owned, from: anna, hours: 72),
            message(1, in: supergroup, from: me, hours: 1), message(2, in: supergroup, from: anna, hours: 1, namespace: ephemeral),
            message(1, in: posts, from: me, hours: 1), message(2, in: posts, from: me, hours: 1, attributes: [paid]), message(3, in: posts, from: me, hours: 24, attributes: [paid]),
            message(4, in: posts, from: me, hours: 72, media: [giveaway(until: now - 1)]), message(5, in: posts, from: me, hours: -24, namespace: scheduled),
            message(6, in: posts, from: me, hours: 72, media: [giveaway(until: now + 24 * 60 * 60)]),
            message(7, in: posts, from: me, hours: 1, attributes: [PublishedSuggestedPostMessageAttribute(currency: .ton)]),
            message(1, in: anna, from: anna, hours: 1), message(2, in: anna, from: anna, hours: 1, media: [TelegramMediaAction(action: .historyScreenshot)]),
        ])
        func ask(_ ids: [Int32], in peer: EngineRawPeer, namespace: Int32 = Namespaces.Message.Cloud, and more: [EngineMessage.Id] = []) -> Question? {
            let count = questions.count
            chat.chat.chatInteraction.deleteMessages(ids.map { EngineMessage.Id(peerId: peer.id, namespace: namespace, id: $0) } + more, nil)
            chat.reach(within: 1) { questions.count > count }
            return questions.count > count ? questions.last : nil
        }

        chat.open(member)
        XCTAssertEqual(ask([1], in: member), .offersEveryone)
        XCTAssertEqual(ask([2], in: member), .onlyMe)
        chat.open(supergroup)
        XCTAssertEqual(ask([1], in: supergroup), .everyone)
        XCTAssertEqual(ask([1], in: owned), .offersEveryone)
        XCTAssertEqual(ask([2], in: member), .onlyMe)
        XCTAssertEqual(ask([1], in: supergroup, and: [EngineMessage.Id(peerId: member.id, namespace: Namespaces.Message.Cloud, id: 3)]), .bothForEveryone)
        XCTAssertEqual(ask([2], in: supergroup, namespace: ephemeral), .onlyMe)
        chat.open(posts)
        XCTAssertEqual(ask([1], in: posts), .everyone)
        XCTAssertEqual(ask([2], in: posts), .starsAreLost)
        XCTAssertEqual(ask([1, 2], in: posts), .starsAreLost)
        XCTAssertEqual(ask([7], in: posts)?.title, "TON Will Be Lost")
        XCTAssertEqual(ask([3], in: posts), .everyone)
        XCTAssertEqual(ask([4], in: posts), .everyone)
        XCTAssertEqual(ask([6], in: posts)?.title, "Do you want to delete the Giveaway Announcement?")
        XCTAssertEqual(ask([1, 6], in: posts)?.title, "Do you want to delete the Giveaway Announcement?")
        XCTAssertEqual(ask([5], in: posts, namespace: scheduled), .onlyMe)
        chat.open(anna)
        XCTAssertEqual(ask([1], in: anna), .onlyMe)
        XCTAssertNil(ask([2], in: anna))

        let last = EngineMessage.Id(peerId: anna.id, namespace: Namespaces.Message.Cloud, id: 1)
        XCTAssertNotNil(chat.write { $0.getMessage(last) })
        answers.last?(false)
        XCTAssertTrue(chat.reach { chat.write { $0.getMessage(last) } == nil })
    }
}
