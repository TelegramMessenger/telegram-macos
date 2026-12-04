import XCTest
import ChatHistoryModel
import Postbox
import TelegramCore
import TelegramTheme
@testable import ChatUI

final class ChatCompactMarkupSupportTests: XCTestCase {
    private let botId = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(7_857_803_525))

    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
    }

    private func entry(_ buttons: [ReplyMarkupButton]) -> (Message, ChatHistoryEntry) {
        let markup = ReplyMarkupMessageAttribute(rows: [ReplyMarkupRow(buttons: buttons)], flags: [.inline], placeholder: nil)
        let message = Message(stableId: 1, stableVersion: 0, id: MessageId(peerId: botId, namespace: Namespaces.Message.Cloud, id: 3_877_785),
                              globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 1_700_000_000,
                              flags: [], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil,
                              author: nil, text: "A licensed casino is now on Telegram\n\nTry it", attributes: [markup], media: [], peers: SimpleDictionary(),
                              associatedMessages: .init(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
        return (message, .MessageEntry(message, message.index, true, .bubble, .Full(rank: nil, rankType: .none, header: .normal), nil, .init()))
    }

    func testStyledButtonWithACustomEmojiIconStaysDrawable() throws {
        let styled = ReplyMarkupButton(title: "Tonplay", titleWhenForwarded: nil, action: .url("https://telegram.me/tonplay/dapp"),
                                       style: ReplyMarkupButton.Style(color: .primary, iconFileId: 5_368_324_170_671_202_286))
        let (message, entry) = entry([styled])
        XCTAssertTrue(ChatCompactChrome.markupSupported(message))
        let first = ChatCompactChrome.markupSource(message, entry: entry, presentation: theme, isIncoming: false)
        XCTAssertTrue(first.supported)
        XCTAssertEqual(first.source?.rows.first?.count, 1)
        let rebuilt = ChatCompactChrome.markupSource(message, entry: entry, presentation: theme, isIncoming: false)
        XCTAssertTrue(rebuilt.supported)
        XCTAssertEqual(rebuilt.source?.rows.first?.first?.title.string, "Tonplay")
        let layout = try XCTUnwrap(rebuilt.source.flatMap { ChatCompactChrome.markup($0, width: 280, scale: 2) })
        XCTAssertEqual(layout.rows.first?.count, 1)
    }

    func testSuggestedPostCommandsStayOutsideTheDrawnKeyboard() {
        let command = ReplyMarkupButton(title: "Approve", titleWhenForwarded: nil, action: .url(SuggestedPostMessageAttribute.commandApprove), style: nil)
        let (message, _) = entry([command])
        XCTAssertFalse(ChatCompactChrome.markupSupported(message))
    }
}
