import ChatModeTypes
import XCTest
import TelegramCore
@testable import HTMLBubbles

final class HTMLDocumentBubblesTests: WidgetTestCase {
    private let botId: Int64 = 8736535756

    private func peerId(_ id: Int64, namespace: EnginePeer.Id.Namespace = Namespaces.Peer.CloudUser) -> EnginePeer.Id {
        return EnginePeer.Id(namespace: namespace, id: EnginePeer.Id.Id._internalFromInt64Value(id))
    }

    private func file(mimeType: String, name: String?, size: Int64?) -> TelegramMediaFile {
        let attributes: [TelegramMediaFileAttribute] = name.map { [.FileName(fileName: $0)] } ?? []
        return TelegramMediaFile(fileId: EngineMedia.Id(namespace: 0, id: 1), partialReference: nil, resource: LocalFileMediaResource(fileId: 1), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: mimeType, size: size, attributes: attributes, alternativeRepresentations: [])
    }

    private func message(author: Int64, media: [EngineRawMedia], incoming: Bool = true, namespace: EngineMessage.Id.Namespace = Namespaces.Message.Cloud) -> EngineRawMessage {
        let user = HTMLDemoCatalog.makeUser(id: peerId(author), name: "Bot", isBot: true)
        var peers = EngineSimpleDictionary<EnginePeer.Id, EngineRawPeer>()
        peers[user.id] = user
        let id = EngineMessage.Id(peerId: user.id, namespace: namespace, id: 10)
        return EngineRawMessage(stableId: 1, stableVersion: 0, id: id, globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 0, flags: incoming ? [.Incoming] : [], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: user, text: "", attributes: [], media: media, peers: peers, associatedMessages: EngineSimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
    }

    private func accepts(_ mimeType: String, _ fileName: String? = nil, size: Int64? = 100) -> Bool {
        HTMLDocumentBubbles.isHTMLDocument(mimeType: mimeType, fileName: fileName, size: size)
    }

    func testMimeAndName() {
        XCTAssertTrue(accepts("text/html"))
        XCTAssertTrue(accepts("TEXT/HTML", "x.bin"))
        XCTAssertTrue(accepts(" text/html\t"))
        XCTAssertTrue(accepts("application/octet-stream", "weather.HTML"))
        XCTAssertTrue(accepts("", ".html"))
        for (mimeType, name) in [("text/html; charset=utf-8", nil), ("application/xhtml+xml", nil), ("text/plain", "notes.txt"), ("text/plain", "page.htm"),
                                 ("text/plain", "page.html.exe"), ("text/plain", "html"), ("", nil)] as [(String, String?)] {
            XCTAssertFalse(accepts(mimeType, name), mimeType)
        }
    }

    func testSizeLimit() {
        XCTAssertTrue(accepts("text/html", size: 1))
        XCTAssertTrue(accepts("text/html", size: 256 * 1024))
        XCTAssertFalse(accepts("text/plain", "page.html", size: 256 * 1024 + 1))
        for size in [256 * 1024 + 1, 0, -1, nil] as [Int64?] { XCTAssertFalse(accepts("text/html", size: size)) }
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
        defaults.set([NSNumber(value: Int64.max), "-5", "", " 7", "7.5", "9223372036854775808", ["8"], Date()], forKey: HTMLDocumentBubbles.debugBotIdsKey)
        XCTAssertEqual(HTMLDocumentBubbles.debugBotIds(defaults), [.max, -5])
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
}
