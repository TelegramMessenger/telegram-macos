import XCTest
import Postbox
import TelegramCore
@testable import HTMLBubbles

final class HTMLDocumentBubblesTests: NovaTestCase {
    private let botId: Int64 = 8736535756

    private func peerId(_ id: Int64, namespace: PeerId.Namespace = Namespaces.Peer.CloudUser) -> PeerId {
        return PeerId(namespace: namespace, id: PeerId.Id._internalFromInt64Value(id))
    }

    private func file(mimeType: String, name: String?, size: Int64?) -> TelegramMediaFile {
        let attributes: [TelegramMediaFileAttribute] = name.map { [.FileName(fileName: $0)] } ?? []
        return TelegramMediaFile(fileId: MediaId(namespace: 0, id: 1), partialReference: nil, resource: LocalFileMediaResource(fileId: 1), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: mimeType, size: size, attributes: attributes, alternativeRepresentations: [])
    }

    private func message(author: Int64, media: [Media], incoming: Bool = true, namespace: MessageId.Namespace = Namespaces.Message.Cloud) -> Message {
        let user = HTMLDemoCatalog.makeUser(id: peerId(author), name: "Bot", isBot: true)
        var peers = SimpleDictionary<PeerId, Peer>()
        peers[user.id] = user
        let id = MessageId(peerId: user.id, namespace: namespace, id: 10)
        return Message(stableId: 1, stableVersion: 0, id: id, globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 0, flags: incoming ? [.Incoming] : [], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: user, text: "", attributes: [], media: media, peers: peers, associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
    }

    func testMimeAndName() {
        XCTAssertTrue(HTMLDocumentBubbles.isHTMLDocument(mimeType: "text/html", fileName: nil, size: 100))
        XCTAssertTrue(HTMLDocumentBubbles.isHTMLDocument(mimeType: "TEXT/HTML", fileName: "x.bin", size: 100))
        XCTAssertTrue(HTMLDocumentBubbles.isHTMLDocument(mimeType: "application/octet-stream", fileName: "weather.HTML", size: 100))
        XCTAssertFalse(HTMLDocumentBubbles.isHTMLDocument(mimeType: "text/plain", fileName: "notes.txt", size: 100))
        XCTAssertFalse(HTMLDocumentBubbles.isHTMLDocument(mimeType: "text/plain", fileName: "page.htm", size: 100))
        XCTAssertFalse(HTMLDocumentBubbles.isHTMLDocument(mimeType: "text/html", fileName: nil, size: nil))
        XCTAssertFalse(HTMLDocumentBubbles.isHTMLDocument(mimeType: "text/html", fileName: nil, size: 0))
    }

    func testSizeLimit() {
        XCTAssertTrue(HTMLDocumentBubbles.isHTMLDocument(mimeType: "text/html", fileName: nil, size: 256 * 1024))
        XCTAssertFalse(HTMLDocumentBubbles.isHTMLDocument(mimeType: "text/html", fileName: nil, size: 256 * 1024 + 1))
    }

    func testAllowlist() {
        XCTAssertTrue(HTMLDocumentBubbles.botIds.contains(botId))
        XCTAssertTrue(HTMLDocumentBubbles.isAllowedAuthor(peerId(botId)))
        XCTAssertFalse(HTMLDocumentBubbles.isAllowedAuthor(peerId(123456)))
        XCTAssertFalse(HTMLDocumentBubbles.isAllowedAuthor(peerId(botId, namespace: Namespaces.Peer.CloudChannel)))
        XCTAssertFalse(HTMLDocumentBubbles.isAllowedAuthor(nil))
    }

    func testDebugAllowlist() {
        let defaults = UserDefaults(suiteName: "HTMLDocumentBubblesTests")!
        defaults.removePersistentDomain(forName: "HTMLDocumentBubblesTests")
        XCTAssertEqual(HTMLDocumentBubbles.debugBotIds(defaults), [])
        defaults.set([NSNumber(value: 42), "77", "junk"], forKey: HTMLDocumentBubbles.debugBotIdsKey)
        XCTAssertEqual(HTMLDocumentBubbles.debugBotIds(defaults), [42, 77])
        defaults.removePersistentDomain(forName: "HTMLDocumentBubblesTests")
    }

    func testMessageDetection() {
        let html = file(mimeType: "text/html", name: "weather.html", size: 2048)
        XCTAssertNotNil(HTMLDocumentBubbles.document(in: message(author: botId, media: [html])))
        XCTAssertNil(HTMLDocumentBubbles.document(in: message(author: 123456, media: [html])))
        XCTAssertNil(HTMLDocumentBubbles.document(in: message(author: botId, media: [html], incoming: false)))
        XCTAssertNil(HTMLDocumentBubbles.document(in: message(author: botId, media: [html], namespace: Namespaces.Message.Local)))
        XCTAssertNil(HTMLDocumentBubbles.document(in: message(author: botId, media: [file(mimeType: "text/html", name: "big.html", size: 300 * 1024)])))
        XCTAssertNil(HTMLDocumentBubbles.document(in: message(author: botId, media: [file(mimeType: "image/png", name: "pic.png", size: 2048)])))
        XCTAssertNil(HTMLDocumentBubbles.document(in: message(author: botId, media: [])))
        XCTAssertNotNil(HTMLDocumentBubbles.document(in: message(author: 99, media: [html]), allowlist: [99]))
    }

    func testPreviewUsesBoundedMarkupHints() {
        let html = "<!--prelude--><style>.sample { display: none }</style><div CLASS='open widget' data-width=320 data-height='210' data-morph>First &amp; <b>second</b></div>"
        XCTAssertTrue(HTMLBubbleState.isWidget(html))
        XCTAssertEqual(HTMLBubbleState.plainText(from: html), "First & second")
        XCTAssertTrue(HTMLBubbleState.isWidget("<!DOCTYPE html><div class='widget'>"))
        XCTAssertTrue(HTMLBubbleState.isWidget("<!doctype html><style>.x{}</style><div CLASS='open widget'>"))
        XCTAssertFalse(HTMLBubbleState.isWidget("<div class=widget>"))
        XCTAssertFalse(HTMLBubbleState.isWidget("<div title='class=widget'>"))
        XCTAssertFalse(HTMLBubbleState.looksLikeHTML("<!--unfinished"))
    }
}
