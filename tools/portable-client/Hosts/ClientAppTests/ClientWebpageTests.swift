@testable import ClientApp
import Foundation
import Postbox
import TelegramCore
import XCTest

final class ClientWebpageTests: XCTestCase {
    private let target = "https://example.org/knots"

    private func page(_ url: String? = nil, site: String? = "Example", title: String? = "Knots", body: String? = "A guide") -> TelegramMediaWebpageContent {
        .Loaded(TelegramMediaWebpageLoadedContent(url: url ?? target, displayUrl: "", hash: 0, type: "article", websiteName: site, title: title, text: body, embedUrl: nil,
                                                 embedType: nil, embedSize: nil, duration: nil, author: "Noor", isMediaLargeByDefault: nil, imageIsVideoCover: false,
                                                 image: nil, file: nil, story: nil, attributes: [], instantPage: nil))
    }

    private func message(_ content: TelegramMediaWebpageContent, _ text: String = "See this", attributes: [MessageAttribute] = []) -> Message {
        let page = TelegramMediaWebpage(webpageId: MediaId(namespace: Namespaces.Media.CloudWebpage, id: 1), content: content)
        return Message(stableId: 1, stableVersion: 0, id: MessageId(peerId: SamplePeers.id(5), namespace: Namespaces.Message.Cloud, id: 1), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil,
                       timestamp: 1_700_000_000, flags: [.Incoming], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: nil, text: text,
                       attributes: attributes, media: [page], peers: SimpleDictionary(), associatedMessages: SimpleDictionary(), associatedMessageIds: [],
                       associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
    }

    func testLoadedPageReplacesPendingAtTheSameMessageId() {
        let pending = message(.Pending(0, target))
        let loaded = message(page())
        XCTAssertEqual(pending.id, loaded.id)
        XCTAssertEqual(ClientParagraph.read(pending, side: "incoming", allowsLinks: true).map(\.kind), [.plain])
        let paragraphs = ClientParagraph.read(loaded, side: "incoming", allowsLinks: true)
        XCTAssertEqual(paragraphs.map(\.kind), [.plain, .preview])
        XCTAssertEqual(paragraphs.last?.runs.map(\.text).joined(), "Example\nKnots\nA guide")
        XCTAssertEqual(paragraphs.last?.runs.map(\.link), Array(repeating: ClientLink.masked + target, count: 3))
    }

    func testLeadingPreviewUsesItsOwnAddressAndKeepsTheOriginalLink() {
        let attribute = WebpagePreviewMessageAttribute(leadingPreview: true, forceLargeMedia: nil, isManuallyAdded: true, isSafe: true)
        let link = TextEntitiesMessageAttribute(entities: [MessageTextEntity(range: 0 ..< 8, type: .TextUrl(url: "https://elsewhere.example"))])
        let paragraphs = ClientParagraph.read(message(page(), attributes: [link, attribute]), side: "outgoing", allowsLinks: true)
        XCTAssertEqual(paragraphs.map(\.kind), [.preview, .plain])
        XCTAssertEqual(paragraphs.first?.runs.first?.link, target)
        XCTAssertEqual(paragraphs.first?.runs.first?.color, "palette.linkBubble_outgoing")
        XCTAssertEqual(paragraphs.last?.runs.first?.link, ClientLink.masked + "https://elsewhere.example")
    }

    func testSuspiciousSenderKeepsFormattedTextWithoutClickableLinksOrPreview() {
        let entities = TextEntitiesMessageAttribute(entities: [MessageTextEntity(range: 0 ..< 8, type: .TextUrl(url: target)), MessageTextEntity(range: 0 ..< 8, type: .Bold)])
        let paragraphs = ClientParagraph.read(message(page(), attributes: [entities]), side: "incoming", allowsLinks: false)
        XCTAssertEqual(paragraphs.map(\.kind), [.plain])
        XCTAssertEqual(paragraphs.first?.runs.first?.text, "See this")
        XCTAssertEqual(paragraphs.first?.runs.first?.weight, "semibold")
        XCTAssertEqual(paragraphs.first?.runs.first?.link, "")
    }

    func testBotCommandsAreInertWhileLinksAreHidden() {
        let command = TextEntitiesMessageAttribute(entities: [MessageTextEntity(range: 0 ..< 6, type: .BotCommand)])
        let entry = message(page(), "/start", attributes: [command])
        let hidden = ClientParagraph.read(entry, side: "incoming", allowsLinks: false)
        XCTAssertEqual(hidden.map(\.kind), [.plain])
        XCTAssertEqual(hidden.first?.runs.first?.text, "/start")
        XCTAssertEqual(hidden.first?.runs.first?.link, "")
        XCTAssertEqual(ClientParagraph.read(entry, side: "incoming", allowsLinks: true).first?.runs.first?.link, ClientLink.command + "/start")
    }

    func testPreviewNormalizesWhitespaceBeforeLimitingOrComparingLines() {
        let entry = message(page(site: "Field Notes", title: "Field\nNotes", body: String(repeating: " ", count: 310) + "A\tguide"))
        let paragraphs = ClientParagraph.read(entry, side: "incoming", allowsLinks: true)
        XCTAssertEqual(paragraphs.last?.runs.map(\.text).joined(), "Field Notes\nA guide")
    }

    func testPageWithoutMessageTextFallsBackToHostAndAuthorAndBoundsTheDescription() {
        let page = page(site: "  ", title: nil, body: String(repeating: "🙂", count: 320))
        let paragraphs = ClientParagraph.read(message(page, ""), side: "incoming", allowsLinks: true)
        XCTAssertEqual(paragraphs.map(\.kind), [.preview])
        XCTAssertEqual(paragraphs.first?.runs.map(\.text).joined(), "example.org\nNoor\n" + String(repeating: "🙂", count: 300) + "…")
    }

    func testOnlyWebAddressesWithAHostCanOpenFromThePreview() {
        for address in ["file:///tmp/notes", "javascript:void(0)", "/relative", "https:///empty", "https://example.org@elsewhere.example", "https://example.org/\nnext"] {
            XCTAssertEqual(ClientParagraph.read(message(page(address)), side: "incoming", allowsLinks: true).map(\.kind), [.plain], address)
        }
    }
}
