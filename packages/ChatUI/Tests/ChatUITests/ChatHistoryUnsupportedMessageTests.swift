import Foundation
import ChatHistoryModel
@testable import InputDataUI
import LoomCompiler
import LoomUI
import TelegramCore
import TelegramTheme
import LoomCore; import PlatformServices; import LoomSignalBridge; import Colors
import XCTest
@testable import ChatUI

final class ChatHistoryUnsupportedMessageTests: ChatUITestCase {
    private func entry(_ message: EngineRawMessage, renderType: ChatItemRenderType = .bubble) -> ChatHistoryEntry {
        .MessageEntry(message, message.index, true, renderType, .Full(rank: nil, rankType: .none, header: .normal), nil, .init())
    }

    private func message(text: String = "", attributes: [EngineMessage.Attribute] = [], media: [EngineRawMedia] = [], bot: Bool = false) -> EngineRawMessage {
        let peerId = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(1))
        let peer = makeChatTestUser(id: peerId, firstName: "Author", botInfo: bot ? BotUserInfo(flags: [], inlinePlaceholder: nil) : nil)
        return makeChatTestMessage(stableId: 1, id: EngineMessage.Id(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 1), timestamp: 1, flags: [.Incoming], author: peer, text: text, attributes: attributes, media: media, peers: EngineSimpleDictionary([peerId: peer]))
    }

    func testUnsupportedClassificationPendingWebpageSpoilersAndCallCards() {
        let unsupported = TelegramMediaUnsupported()
        XCTAssertNotNil(ChatMessageEligibility.unsupportedMessage(in: entry(message())))
        XCTAssertNotNil(ChatMessageEligibility.unsupportedMessage(in: entry(message(media: [unsupported], bot: true), renderType: .list)))
        XCTAssertNil(ChatMessageEligibility.unsupportedMessage(in: entry(message(bot: true))))
        XCTAssertNil(ChatMessageEligibility.unsupportedMessage(in: entry(message(text: "Hello"))))
        let captioned = message(text: "Caption", media: [unsupported])
        XCTAssertNil(ChatMessageEligibility.unsupportedMessage(in: entry(captioned)))
        XCTAssertTrue(ChatMessageEligibility.hasUnsupportedAttachment(EngineMessage(captioned)))
        XCTAssertEqual(ChatHistoryContentFallbackItem.summary(for: captioned, restrictedText: nil), "Caption")

        XCTAssertNil(ChatMessageEligibility.unsupportedMessage(in: .groupedPhotos([entry(message(media: [unsupported])), entry(message(text: "Caption"))], groupInfo: EngineMessage.GroupInfo(stableId: 1))))
        XCTAssertNil(ChatMessageEligibility.unsupportedMessage(in: .groupedPhotos([], groupInfo: EngineMessage.GroupInfo(stableId: 2))))

        let url = "https://example.com"
        let pending = message(text: url, media: [TelegramMediaWebpage(webpageId: EngineMedia.Id(namespace: 0, id: 1), content: .Pending(0, url))])
        guard case .ignored? = ChatCompactTextEntry.webpage(pending, allowsPreview: true) else { return XCTFail() }
        XCTAssertNil(ChatMessageEligibility.unsupportedMessage(in: entry(pending)))
        XCTAssertEqual(ChatHistoryContentFallbackItem.summary(for: pending, restrictedText: nil), url)

        let richSpoiler = message(attributes: [RichTextMessageAttribute(instantPage: InstantPage(blocks: [.paragraph(.plain("New commits in main")), .paragraph(.concat([.plain("Secret "), .textSpoiler(text: .plain("concealed"))]))], media: [:], isComplete: true, rtl: false, url: "", views: nil), fullInstantPage: nil)])
        XCTAssertNil(ChatMessageEligibility.unsupportedMessage(in: entry(richSpoiler)))
        let richSummary = ChatHistoryContentFallbackItem.summary(for: richSpoiler, restrictedText: nil)
        XCTAssertTrue(richSummary.hasPrefix("New commits in main Secret ") && !richSummary.contains("concealed"))
        XCTAssertEqual(ChatHistoryContentFallbackItem.summary(for: richSpoiler, restrictedText: "Restricted"), "Restricted")
        let emptyRich = message(attributes: [RichTextMessageAttribute(instantPage: InstantPage(blocks: [], media: [:], isComplete: true, rtl: false, url: "", views: nil), fullInstantPage: nil)])
        XCTAssertEqual(ChatHistoryContentFallbackItem.summary(for: emptyRich, restrictedText: nil), L.voiceOver.chatMessage)

        let plainSpoiler = ChatHistoryContentFallbackItem.summary(for: message(text: "hide this", attributes: [TextEntitiesMessageAttribute(entities: [.init(range: 0..<4, type: .Spoiler)])]), restrictedText: nil)
        XCTAssertTrue(!plainSpoiler.contains("hide") && plainSpoiler.hasSuffix(" this"))

        for call in [message(media: [TelegramMediaAction(action: .phoneCall(callId: 1, discardReason: .missed, duration: nil, isVideo: false))]), message(media: [TelegramMediaAction(action: .conferenceCall(.init(callId: 2, duration: nil, flags: [], otherParticipants: [])))])] {
            XCTAssertTrue(ChatCompactCallCard.handles(EngineMessage(call)) && ChatMessageEligibility.unsupportedMessage(in: entry(call)) == nil)
        }
    }
}

extension ChatHistoryMediaModeTests {
    func testThePressedUpdateOfAnUnsupportedMessageOpensThePageThatLooksForOne() throws {
        try cardContext { context, peer, _ in
            let interaction = ChatInteraction(chatLocation: .peer(peer.id), context: LoomMediaTestContext(account: context.account, accountManager: context.accountManager), mode: .history)
            let message = makeChatTestMessage(stableId: 82, id: EngineMessage.Id(peerId: peer.id, namespace: Namespaces.Message.Cloud, id: 82), timestamp: 1, flags: [.Incoming], author: peer, media: [TelegramMediaUnsupported()])
            let item = try XCTUnwrap(ChatCompactUnsupportedItem.make(CGSize(width: 420, height: 0), entry: bubbleTestEntry(message, isRead: false), interaction: interaction, presentation: theme, channelCommentButton: nil)), page = "settings.appupdate"
            LoomScreenIndex.added[page] = LoomScreenEntry(source: .binary(try LoomCompiler.compile("meta host = \"ChatUITests.OpenedGiftPage\"\nRect()").encoded()), header: LoomScreenHeader(id: page))
            defer { (LoomScreenIndex.added[page], OpenedGiftPage.opened) = (nil, []) }
            item.updateApp()
            XCTAssertEqual(OpenedGiftPage.opened.map(\.state), [["modal": true, "check": true]])
        }
    }

    func testUnsupportedWarningUsesTheSameHitFrameAfterArtworkRefusal() throws {
        applyMacEnglishStrings()
        try cardContext { _, peer, interaction in
            var mounted: ChatUnsupportedPreviewMount?
            let width: CGFloat = 420
            for flags: EngineMessage.Flags in [[.Incoming], []] {
                let message = makeChatTestMessage(stableId: 81, id: EngineMessage.Id(peerId: peer.id, namespace: Namespaces.Message.Cloud, id: 81), timestamp: 1, flags: flags, author: peer, media: [TelegramMediaUnsupported()])
                let item = try XCTUnwrap(ChatCompactUnsupportedItem.make(CGSize(width: width, height: 0), entry: bubbleTestEntry(message, isRead: false), interaction: interaction, presentation: theme, channelCommentButton: nil))
                _ = item.makeSize(width, oldWidth: 0)
                let measured = item.layout
                XCTAssertTrue(item.drawnUpdateAction.name == measured.action && item.accessibilityLabel == measured.title && item.accessibilityValue == measured.subtitle)
                _ = item.makeSize(width, oldWidth: width)
                XCTAssertTrue(measured === item.layout)
                let frame = CGRect(x: 0, y: 0, width: width, height: item.height)
                if let mounted { XCTAssertTrue(mounted.bind(item, in: frame, animated: false)) } else { mounted = try XCTUnwrap(ChatUnsupportedPreviewMount(item: item, frame: frame)) }
                let view = try XCTUnwrap(mounted?.view), pill = item.layout.pillRect(in: item.cardFrame)
                XCTAssertTrue(try view.pageRect(id: "unsupported-warning") == item.cardFrame && view.pageRect(id: "unsupported-update") == pill && view.pageRect(id: "unsupported-row") == frame && LoomRecordFields(view.runtime.value(of: "warning")).text("subtitle") == item.layout.subtitle && view.subviews.isEmpty && view.interactiveRegion(at: CGPoint(x: 1, y: 1)) == nil && view.interactiveRegion(at: CGPoint(x: pill.midX, y: pill.midY))?.id == "unsupported-update")
            }
        }
    }
}
