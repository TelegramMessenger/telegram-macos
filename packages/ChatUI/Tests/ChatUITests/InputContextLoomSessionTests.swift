import ChatCore
import AppKit
import XCTest
import TelegramMedia
import LoomCompiler
@testable import ChatInputPanel
@testable import InlineStickerLayer
import LoomUI
import Postbox
import TelegramCore
import LoomAppKit; import Colors; import FoundationUtils; import TelegramTheme
@testable import ChatUI
@testable import LockdownMode

final class InputContextLoomSessionTests: XCTestCase {
    func testEntryEqualityRecordKeysAndMediaNaming() throws {
        let bot = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(5))
        let otherBot = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(6))
        let switchPeer = try JSONDecoder().decode(ChatContextResultSwitchPeer.self, from: Data(#"{"text":"Open","startParam":"start"}"#.utf8))
        XCTAssertEqual(InputContextEntry.switchPeer(bot, switchPeer), .switchPeer(bot, switchPeer))
        XCTAssertNotEqual(InputContextEntry.switchPeer(bot, switchPeer), .switchPeer(otherBot, switchPeer))
        XCTAssertNotEqual(InputContextEntry.webView(botId: bot, text: "Open", url: "https://example.com"), .webView(botId: bot, text: "Open", url: "https://example.org"))
        XCTAssertEqual(InputContextEntry.setupQuickReplies, .setupQuickReplies)
        XCTAssertNotEqual(InputContextEntry.setupQuickReplies, .inlineRestricted(""))
        XCTAssertEqual(InputContextEntry.inlineRestricted("Restricted"), .inlineRestricted("Restricted"))
        XCTAssertNotEqual(InputContextEntry.inlineRestricted("Restricted"), .inlineRestricted("Blocked"))
        XCTAssertNotEqual(InputContextEntry.hashtag("news"), .hashtag("events"))

        let first = clueFile(1), second = clueFile(2)
        let emoji = InputContextEntry.emoji(["🙂"], [first], true)
        XCTAssertEqual(emoji, .emoji(["🙂"], [first], true))
        XCTAssertNotEqual(emoji, .emoji(["🙃"], [first], true))
        XCTAssertNotEqual(emoji, .emoji(["🙂"], [second], true))
        XCTAssertNotEqual(emoji, .emoji(["🙂"], [first], false))

        let row = InputMediaContextRow(entries: [], results: [], sizes: [.init(width: 30, height: 40)])
        XCTAssertEqual(InputContextEntry.contextMediaResult(1, nil, row), .contextMediaResult(2, nil, row))
        XCTAssertNotEqual(InputContextEntry.contextMediaResult(1, nil, row), .contextMediaResult(1, nil, .init(entries: [], results: [], sizes: [])))

        let message = makeChatTestMessage(stableId: 1, id: MessageId(peerId: bot, namespace: Namespaces.Message.Cloud, id: 1), timestamp: 0, text: "Hello")
        XCTAssertEqual(InputContextEntry.shortcut(.init(id: nil, shortcut: "hello", topMessage: EngineMessage(message), totalCount: 1)).identity, String("hello".hashValue))
        XCTAssertEqual(InputContextEntry.shortcut(.init(id: 42, shortcut: "hello", topMessage: EngineMessage(message), totalCount: 1)).identity, "42")
        XCTAssertEqual(InputContextEntry.message(message), .message(message))

        let name = InputContextLoomMedia.name("-1000:3", revision: -42)
        XCTAssertEqual(InputContextLoomMedia.key(name), "-1000:3")
        XCTAssertNotEqual(name, InputContextLoomMedia.name("-1000:3", revision: 7))
        XCTAssertNil(InputContextLoomMedia.key("inputContextClue:5:0"))
        XCTAssertNil(InputContextLoomMedia.key("inputContext:hash"))
        XCTAssertEqual(InputContextLoomMedia.key(InputContextLoomMedia.widgetName("-1000")), "-1000")
        XCTAssertNotEqual(InputContextLoomMedia.widgetName("-1000"), InputContextLoomMedia.name("-1000"))

        let clue = InputContextLoomMedia.clueName("-5:0", file: first)
        XCTAssertNotEqual(clue, InputContextLoomMedia.clueName("-5:0", file: second))
        XCTAssertEqual(InputContextLoomMedia.clue(clue)?.key, "-5:0")
        XCTAssertEqual(InputContextLoomMedia.clue(clue)?.file, InputContextLoomMedia.clueFile(first))
        XCTAssertNil(InputContextLoomMedia.clue("inputContextClue:-5:0"))
        XCTAssertNil(InputContextLoomMedia.key(clue))
    }

    func testStickerArtworkBlankMaskRoundsLikeLegacyAndKeepsThumbnailSilhouettes() throws {
        UITestBootstrap.install()
        installImageDecodeFixture()
        let radius = InputContextLoomMedia.stickerShimmer.blankCornerRadius
        XCTAssertEqual(radius, 10)
        let size = CGSize(width: 40, height: 40)
        func check(_ host: LoomLayerHost, id: String, size: CGSize, radius: CGFloat) throws {
            let el = try XCTUnwrap(host.element(id: id))
            XCTAssertEqual(host.frame(of: el), CGRect(origin: .zero, size: size))
            XCTAssertEqual(el.style.cornerRadius, radius)
        }
        func mask(_ host: LoomLayerHost) throws -> NSBitmapImageRep {
            guard case let .record(fields)? = host.value(of: "silhouette"), let name = fields["image"]?.asString else { throw NSError(domain: "mask", code: 1) }
            let images = try XCTUnwrap(host.images)
            XCTAssertTrue(images.handles(name))
            var image: CGImage?
            let req = images.loadImage(name, size: size, scale: 1) { loaded, _ in image = loaded }
            let deadline = Date().addingTimeInterval(2)
            while image == nil, Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
            withExtendedLifetime(req) {}
            return NSBitmapImageRep(cgImage: try XCTUnwrap(image))
        }

        let blank = StickerSilhouetteShimmer()
        blank.update(foregroundColor: .black, shimmeringColor: .white, data: nil, size: size, imageSize: size, blankCornerRadius: radius)
        let blankHost = try XCTUnwrap(blank.host)
        XCTAssertTrue(blank.layer === blankHost.layer && blankHost.element(id: "silhouette") == nil)
        try check(blankHost, id: "blank", size: size, radius: 10)
        blank.update(foregroundColor: .black, shimmeringColor: .white, data: nil, size: size, imageSize: size)
        try check(blankHost, id: "blank", size: size, radius: 4)

        let thumbnail = Data([0, 128, 203, 40, 128, 203, 40, 168, 203, 0, 168])
        let rounded = StickerSilhouetteShimmer(), inline = StickerSilhouetteShimmer()
        rounded.update(foregroundColor: .black, shimmeringColor: .white, data: thumbnail, size: size, imageSize: size, blankCornerRadius: radius)
        inline.update(foregroundColor: .black, shimmeringColor: .white, data: thumbnail, size: size, imageSize: size)
        let rHost = try XCTUnwrap(rounded.host), iHost = try XCTUnwrap(inline.host)
        XCTAssertNil(rHost.element(id: "blank")); XCTAssertNotNil(rHost.element(id: "silhouette"))
        let s1 = try mask(rHost), s2 = try mask(iHost)
        XCTAssertEqual(s1.colorAt(x: 3 * s1.pixelsWide / 40, y: s1.pixelsHigh / 40)?.alphaComponent, 1)
        XCTAssertEqual(s1.tiffRepresentation, s2.tiffRepresentation)

        let largeSize = CGSize(width: 72, height: 72)
        let large = StickerShimmer()
        large.update(backgroundColor: nil, data: nil, size: largeSize, imageSize: largeSize, cornerRadius: radius)
        try check(try XCTUnwrap(large.host), id: "sweep", size: largeSize, radius: 10)
    }

    func testPlacementScrollAndPaginationAcrossSearchAndInline() {
        let s1 = InputContextLoomMedia(chatInteraction: nil) { _ in }
        let rows = makeRows(count: 6, height: 40, rendering: s1)
        s1.didScroll(y: 20, rect: scrollRect(offset: 20, documentHeight: 240))
        var notifications = 0
        s1.onScroll = { notifications += 1 }
        _ = s1.prepare(rows, result: nil)
        s1.didScroll(y: 10, rect: scrollRect(offset: 10, documentHeight: 240))
        s1.didScroll(y: 0, rect: scrollRect(offset: 0, documentHeight: 120))
        XCTAssertEqual(notifications, 0)
        s1.finishPlacement(); s1.finishPlacement()
        XCTAssertEqual(notifications, 1)

        _ = s1.prepare(makeRows(count: 4, height: 42, rendering: s1), result: nil)
        s1.didScroll(y: 0, rect: scrollRect(offset: 0, documentHeight: 168))
        s1.finishPlacement()
        XCTAssertEqual(notifications, 1)

        XCTAssertTrue(s1.prepare(makeRows(count: 10, height: 60, rendering: s1), result: nil, loadInlinePage: {}, inlinePage: false))
        s1.finishPlacement()
        XCTAssertFalse(s1.prepare(makeRows(count: 20, height: 60, rendering: s1), result: nil, loadInlinePage: {}, inlinePage: true))
        s1.finishPlacement()
        XCTAssertTrue(s1.prepare(makeRows(count: 20, height: 60, rendering: s1), result: nil, loadInlinePage: {}, inlinePage: false))

        for kind in ["searchMessages", "inline"] {
            let session = InputContextLoomMedia(chatInteraction: nil) { _ in }
            var calls: [String] = []
            let load = { calls.append("loadMore") }
            session.onScroll = { calls.append("didScroll") }
            let result: ChatPresentationInputQueryResult? = kind == "searchMessages" ? .searchMessages(([], nil, { _ in load() }), [], "query") : nil
            _ = session.prepare(makeRows(count: 100, height: 44, rendering: session), result: result, loadInlinePage: kind == "inline" ? load : nil)
            session.finishPlacement()
            session.didScroll(y: 3432, rect: scrollRect(offset: 3432))
            session.didScroll(y: 3433, rect: scrollRect(offset: 3433), allowsPagination: false)
            XCTAssertEqual(calls, ["didScroll", "didScroll"], kind)
            calls.removeAll()
            session.didScroll(y: 3434, rect: scrollRect(offset: 3434))
            XCTAssertEqual(calls, ["loadMore", "didScroll"], kind)
            calls.removeAll()
            session.didScroll(y: 3432, rect: scrollRect(offset: 3432))
            session.didScroll(y: 3434, rect: scrollRect(offset: 3434))
            XCTAssertEqual(calls, ["didScroll", "didScroll"], kind)
        }
    }

    func testRecordCacheReuseAndWidgetLockdownBoundaries() {
        let cache = InputContextLoomRecordCache()
        var built: [String] = []
        let build: (InputContextEntry, String, CGFloat?, Int64?) -> InputContextLoomRecordCache.Record? = { _, id, _, rev in
            built.append(id)
            return .init(value: .list([.string(id), .int(Int(rev ?? 0))]), peer: nil, widget: true)
        }
        let tags: [InputContextEntry] = [.hashtag("one"), .quickSearchHashtag("two", nil)]
        let first = cache.rows(tags, kind: "hashtags", build: build)
        XCTAssertEqual(built.count, 2); built.removeAll()
        XCTAssertEqual(cache.rows(tags, kind: "hashtags", build: build).value, first.value)
        XCTAssertTrue(built.isEmpty)
        let changed: [InputContextEntry] = [.hashtag("one"), .quickSearchHashtag("new", nil), .hashtag("inserted")]
        _ = cache.rows(changed, kind: "hashtags", build: build)
        XCTAssertEqual(built, changed.dropFirst().map(\.identity))

        built.removeAll()
        let stickers = InputMediaStickersRow(entries: [], results: [], sizes: [], maxCount: 3)
        let st1 = cache.rows([.sticker(stickers)], kind: "stickers", build: build)
        XCTAssertEqual(cache.rows([.sticker(stickers)], kind: "stickers", build: build).value, st1.value)
        XCTAssertEqual(built.count, 1)

        let bot = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(5))
        let w1 = widgetResult(id: "first"), w2 = widgetResult(id: "second")
        let col = ChatContextResultCollection(botId: bot, peerId: bot, query: "q", geoPoint: nil, queryId: 1, nextOffset: nil, presentation: .list, switchPeer: nil, webView: nil, results: [w1, w2], cacheTimeout: 0)
        built.removeAll()
        let wInit = cache.rows([.contextResult(col, w1, 7), .contextResult(col, w2, 8)], kind: "inline", allowsWidgets: true, build: build)
        let wIds = built; built.removeAll()
        let repeated: [InputContextEntry] = [.contextResult(col, w1, 9), .contextResult(col, w2, 10)]
        XCTAssertEqual(cache.rows(repeated, kind: "inline", allowsWidgets: true, build: build).value, wInit.value)
        XCTAssertTrue(built.isEmpty)
        cache.widgetHeights.set(160, for: InputContextLoomWidgetHeights.key(col, w2))
        XCTAssertEqual(cache.rows(repeated, kind: "inline", allowsWidgets: true, build: build).value, wInit.value)
        XCTAssertEqual(built, Array(wIds.suffix(1)))

        let suite = "InputContextLoomLockdown-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        LockdownMode.defaults = defaults
        defer { defaults.removePersistentDomain(forName: suite); LockdownMode.defaults = .standard }

        let session = InputContextLoomMedia(chatInteraction: nil, widgetHeights: cache.widgetHeights) { _ in }
        _ = session.prepare(.init(value: .list([]), kind: "inline", entries: ["7": .contextResult(col, w1, 7)], peers: [], widgetIds: ["7"]), result: nil)
        XCTAssertNotNil(session.widget(for: "7", result: w1))
        XCTAssertNil(session.widget(for: "8", result: w1))
        session.widgetReported("7", height: 180)
        let key = InputContextLoomWidgetHeights.key(col, w1)
        XCTAssertEqual(cache.widgetHeights.height(key), 180)
        cache.clear()
        XCTAssertEqual(cache.widgetHeights.height(key), 180)

        LockdownMode.isEnabled = true
        LockdownMode.setRule(.never, for: .miniApps)
        XCTAssertFalse(InputContextEntry.allowsWidgets)
        XCTAssertNil(session.widget(for: "7", result: w1))
        session.widgetReported("7", height: 40)
        XCTAssertEqual(cache.widgetHeights.height(key), 180)
        LockdownMode.isEnabled = false

        _ = session.prepare(.init(value: .list([]), kind: "inline", entries: [:], peers: []), result: nil)
        XCTAssertNil(session.widget(for: "7", result: w1))
        session.clear()
        XCTAssertNil(cache.widgetHeights.height(key))
    }

    private func widgetResult(id: String = "w") -> ChatContextResult {
        .externalReference(.init(queryId: 1, id: id, type: "article", title: "Widget", description: nil, url: nil, content: nil, thumbnail: nil, message: .widget(media: TelegramMediaWidget(width: 300, height: 0, payload: Data()), caption: "", entities: nil, replyMarkup: nil)))
    }

    private func clueFile(_ id: Int64) -> TelegramMediaFile {
        makeChatTestMediaFile(fileId: MediaId(namespace: 0, id: id), resource: LocalFileMediaResource(fileId: id), mimeType: "application/x-tgsticker", size: nil, attributes: [])
    }

    private var renderedViews: [LoomView] = []

    private func makeRows(count: Int, height: CGFloat, rendering session: InputContextLoomMedia) -> InputContextLoomRows {
        if let view = try? LoomView(document: LoomCompiler.compile("state paginationHeights = []\nSpacer()"), frame: NSRect(x: 0, y: 0, width: 400, height: 400)) {
            view.runtime.set("paginationHeights", .list(Array(repeating: .double(Double(height)), count: count)))
            session.view = view
            renderedViews.append(view)
        }
        return .init(value: .list([]), kind: "searchMessages", entries: [:], peers: [])
    }

    private func scrollRect(offset: CGFloat, documentHeight: CGFloat = 4400) -> CGRect {
        CGRect(x: 0, y: offset + 220, width: 400, height: documentHeight)
    }
}
