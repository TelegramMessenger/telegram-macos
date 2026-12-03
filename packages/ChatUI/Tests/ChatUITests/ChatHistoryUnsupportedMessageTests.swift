import ChatHistoryModel
import Postbox
import TelegramCore
import TelegramTheme
import XCTest
@testable import ChatUI

final class ChatHistoryUnsupportedMessageTests: XCTestCase {
    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
    }

    func testUpdateCardUsesReleaseMessageClassification() {
        let unsupported = TelegramMediaUnsupported()
        XCTAssertNotNil(ChatMessageEligibility.unsupportedMessage(in: entry(message())))
        XCTAssertNotNil(ChatMessageEligibility.unsupportedMessage(in: entry(message(media: [unsupported], bot: true), renderType: .list)))
        XCTAssertNil(ChatMessageEligibility.unsupportedMessage(in: entry(message(bot: true))))
        XCTAssertNil(ChatMessageEligibility.unsupportedMessage(in: entry(message(text: "Hello"))))
        XCTAssertNil(ChatMessageEligibility.unsupportedMessage(in: entry(message(text: "Caption", media: [unsupported]))))
        XCTAssertTrue(ChatMessageEligibility.hasUnsupportedAttachment(message(text: "Caption", media: [unsupported])))
    }

    func testGroupedEntryDoesNotUseTheFirstMessageToShowAnUpdateCard() {
        let group = ChatHistoryEntry.groupedPhotos([entry(message(media: [TelegramMediaUnsupported()])), entry(message(text: "Caption"))],
                                                   groupInfo: MessageGroupInfo(stableId: 1))
        XCTAssertNil(ChatMessageEligibility.unsupportedMessage(in: group))
        XCTAssertNil(ChatMessageEligibility.unsupportedMessage(in: .groupedPhotos([], groupInfo: MessageGroupInfo(stableId: 2))))
    }

    func testPendingWebpageKeepsTheMessageText() {
        let url = "https://example.com"
        let webpage = TelegramMediaWebpage(webpageId: MediaId(namespace: 0, id: 1), content: .Pending(0, url))
        let pending = message(text: url, media: [webpage])
        guard case .ignored? = ChatCompactTextEntry.webpage(pending, allowsPreview: true) else {
            return XCTFail("Expected the pending preview to be ignored while its message remains visible")
        }
        XCTAssertNil(ChatMessageEligibility.unsupportedMessage(in: entry(pending)))
        XCTAssertEqual(ChatHistoryContentFallbackItem.summary(for: pending, restrictedText: nil), url)
    }

    func testRichFallbackDoesNotRevealSpoilersOrShowAnUpdateCard() {
        let page = InstantPage(blocks: [.paragraph(.textSpoiler(text: .plain("concealed")))], media: [:], isComplete: true, rtl: false, url: "", views: nil)
        let rich = message(attributes: [RichTextMessageAttribute(instantPage: page, fullInstantPage: nil)])
        XCTAssertNil(ChatMessageEligibility.unsupportedMessage(in: entry(rich)))
        XCTAssertFalse(ChatHistoryContentFallbackItem.summary(for: rich, restrictedText: nil).contains("concealed"))
        XCTAssertEqual(ChatHistoryContentFallbackItem.summary(for: rich, restrictedText: "Restricted"), "Restricted")
    }

    func testRichFallbackShowsThePostTextInsteadOfAGenericMessage() {
        let page = InstantPage(blocks: [.paragraph(.plain("New commits in main")), .paragraph(.concat([.plain("Secret "), .textSpoiler(text: .plain("concealed"))]))],
                               media: [:], isComplete: true, rtl: false, url: "", views: nil)
        let rich = message(attributes: [RichTextMessageAttribute(instantPage: page, fullInstantPage: nil)])
        let summary = ChatHistoryContentFallbackItem.summary(for: rich, restrictedText: nil)
        XCTAssertTrue(summary.hasPrefix("New commits in main Secret "))
        XCTAssertFalse(summary.contains("concealed"))
        let empty = message(attributes: [RichTextMessageAttribute(instantPage: InstantPage(blocks: [], media: [:], isComplete: true, rtl: false, url: "", views: nil), fullInstantPage: nil)])
        XCTAssertEqual(ChatHistoryContentFallbackItem.summary(for: empty, restrictedText: nil), L.voiceOver.chatMessage)
    }

    func testFallbackKeepsCaptionsAndMasksPlainTextSpoilers() {
        let caption = message(text: "Caption", media: [TelegramMediaUnsupported()])
        XCTAssertEqual(ChatHistoryContentFallbackItem.summary(for: caption, restrictedText: nil), "Caption")
        let spoiled = message(text: "hide this", attributes: [TextEntitiesMessageAttribute(entities: [.init(range: 0..<4, type: .Spoiler)])])
        let summary = ChatHistoryContentFallbackItem.summary(for: spoiled, restrictedText: nil)
        XCTAssertFalse(summary.contains("hide"))
        XCTAssertTrue(summary.hasSuffix(" this"))
    }

    func testCallActionsHaveACompactCardAndDoNotNeedAnUpdate() {
        let phone = message(media: [TelegramMediaAction(action: .phoneCall(callId: 1, discardReason: .missed, duration: nil, isVideo: false))])
        let conference = message(media: [TelegramMediaAction(action: .conferenceCall(.init(callId: 2, duration: nil, flags: [], otherParticipants: [])))])
        for call in [phone, conference] {
            XCTAssertTrue(ChatCompactCallCard.handles(call))
            XCTAssertNil(ChatMessageEligibility.unsupportedMessage(in: entry(call)))
        }
    }

    private func entry(_ message: Message, renderType: ChatItemRenderType = .bubble) -> ChatHistoryEntry {
        .MessageEntry(message, message.index, true, renderType, .Full(rank: nil, rankType: .none, header: .normal), nil, .init())
    }

    private func message(text: String = "", attributes: [MessageAttribute] = [], media: [Media] = [], bot: Bool = false) -> Message {
        let peerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(1))
        let peer = TelegramUser(id: peerId, accessHash: nil, firstName: "Author", lastName: nil, username: nil, phone: nil, photo: [],
                                botInfo: bot ? BotUserInfo(flags: [], inlinePlaceholder: nil) : nil, restrictionInfo: nil, flags: [], emojiStatus: nil,
                                usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil,
                                subscriberCount: nil, verificationIconFileId: nil)
        var peers = SimpleDictionary<PeerId, Peer>()
        peers[peerId] = peer
        return Message(stableId: 1, stableVersion: 0, id: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 1),
                       globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 1, flags: [.Incoming], tags: [],
                       globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: peer, text: text, attributes: attributes, media: media,
                       peers: peers, associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:],
                       associatedThreadInfo: nil, associatedStories: [:])
    }
}
