import XCTest
import Postbox
import TelegramCore
@testable import LocalAgent

final class AgentRichTextTests: LocalAgentTestCase {
    private let page = InstantPage(blocks: [
        .header(.bold(.plain("Pyth announces revenue of $13.67M"))),
        .divider,
        .paragraph(.concat([.plain("Sponsor: "), .url(text: .plain("Rainbet.com"), url: "https://rainbet.com", webpageId: nil)])),
        .list(items: [.text(.plain("one"), nil, nil), .text(.plain("two"), nil, nil)], ordered: true),
        .blockQuote(blocks: [.paragraph(.plain("quoted"))], caption: .empty, collapsed: nil)
    ], media: [:], isComplete: true, rtl: false, url: "", views: nil)

    func testRichPagesReadAsPlainText() {
        XCTAssertEqual(AgentRichText.text(page), "Pyth announces revenue of $13.67M\nSponsor: Rainbet.com\n1. one\n2. two\n> quoted")
    }

    func testARichMessageWithoutTextIsDescribedByItsPage() {
        let peerId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(42))
        let message = Message(stableId: 1, stableVersion: 0, id: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 7), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 0, flags: [.Incoming], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: nil, text: "", attributes: [RichTextMessageAttribute(instantPage: page, fullInstantPage: nil)], media: [], peers: SimpleDictionary(), associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
        let text = TelegramAgentEnvironment.describe(message)
        XCTAssertTrue(text.contains("Pyth announces revenue of $13.67M"), text)
        XCTAssertTrue(text.contains("Sponsor: Rainbet.com"), text)
    }
}
