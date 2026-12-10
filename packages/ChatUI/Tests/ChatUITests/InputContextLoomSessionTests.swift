import AppKit
import XCTest
import InlineMediaGrid
import LoomCore
import LoomNativeShimmer
import Postbox
import ShortPeerRow
import TelegramCore
import TGUIKit
@testable import ChatUI
@testable import LockdownMode

final class InputContextLoomSessionTests: XCTestCase {
    func testStickerCellBlankMaskRoundsLikeLegacyAndKeepsThumbnailSilhouettes() throws {
        UITestBootstrap.install()
        let radius = InputContextLoomStickerCell.shimmer.blankCornerRadius
        func bitmap(layer: CALayer, content: CALayer) throws -> NSBitmapImageRep {
            defer { withExtendedLifetime(layer) {} }
            let deadline = Date().addingTimeInterval(2)
            while content.contents == nil, Date() < deadline {
                RunLoop.main.run(until: Date().addingTimeInterval(0.01))
            }
            let image = try XCTUnwrap(content.contents)
            return NSBitmapImageRep(cgImage: image as! CGImage)
        }
        func silhouetteMask(data: Data?, radius: CGFloat?) throws -> NSBitmapImageRep {
            let size = CGSize(width: 40, height: 40)
            let layer = SilhouetteShimmerLayer()
            layer.update(foregroundColor: .black, shimmeringColor: .white, data: data, size: size, imageSize: size, blankCornerRadius: radius)
            return try bitmap(layer: layer, content: XCTUnwrap(layer.sublayers?.first))
        }
        func alpha(_ bitmap: NSBitmapImageRep, x: Int, y: Int, side: Int = 40) -> CGFloat? {
            bitmap.colorAt(x: x * bitmap.pixelsWide / side, y: y * bitmap.pixelsHigh / side)?.alphaComponent
        }
        let blank = try silhouetteMask(data: nil, radius: radius)
        let inline = try silhouetteMask(data: nil, radius: nil)
        XCTAssertEqual(radius, 10)
        XCTAssertEqual(alpha(blank, x: 3, y: 1), 0)
        XCTAssertEqual(alpha(blank, x: 20, y: 20), 1)
        XCTAssertEqual(alpha(inline, x: 3, y: 1), 1)

        let thumbnail = Data([0, 128, 203, 40, 128, 203, 40, 168, 203, 0, 168])
        let silhouette = try silhouetteMask(data: thumbnail, radius: radius)
        let inlineSilhouette = try silhouetteMask(data: thumbnail, radius: nil)
        XCTAssertEqual(alpha(silhouette, x: 3, y: 1), 1)
        XCTAssertEqual(silhouette.tiffRepresentation, inlineSilhouette.tiffRepresentation)

        let largeSize = CGSize(width: 72, height: 72)
        let large = ShimmerLayer()
        large.update(backgroundColor: nil, data: nil, size: largeSize, imageSize: largeSize, cornerRadius: radius)
        let largeMask = try bitmap(layer: large, content: XCTUnwrap(large.mask))
        XCTAssertEqual(alpha(largeMask, x: 3, y: 1, side: 72), 0)
        XCTAssertEqual(alpha(largeMask, x: 36, y: 36, side: 72), 1)
    }

    func testPlacementNotifiesOnceWhenTheOffsetChanges() {
        let session = InputContextLoomSession(chatInteraction: nil) { _ in }
        let rows = makeRows(count: 6, height: 40)
        session.didScroll(y: 20, rect: scrollRect(offset: 20, documentHeight: 240))
        var notifications = 0
        session.onScroll = { notifications += 1 }

        _ = session.prepare(rows, result: nil)
        session.didScroll(y: 10, rect: scrollRect(offset: 10, documentHeight: 240))
        session.didScroll(y: 0, rect: scrollRect(offset: 0, documentHeight: 120))
        XCTAssertEqual(notifications, 0)
        session.finishPlacement()
        session.finishPlacement()
        XCTAssertEqual(notifications, 1)
    }

    func testPlacementDoesNotNotifyWhenTheOffsetStaysAtZero() {
        let session = InputContextLoomSession(chatInteraction: nil) { _ in }
        var notifications = 0
        session.onScroll = { notifications += 1 }

        _ = session.prepare(makeRows(count: 5, height: 42), result: nil)
        session.finishPlacement()
        _ = session.prepare(makeRows(count: 4, height: 42), result: nil)
        session.didScroll(y: 0, rect: scrollRect(offset: 0, documentHeight: 168))
        session.finishPlacement()
        XCTAssertEqual(notifications, 0)
    }

    func testSearchPaginatesAtTheLegacyOffsetBeforeNotifyingDidScroll() {
        let session = InputContextLoomSession(chatInteraction: nil) { _ in }
        var calls: [String] = []
        session.onScroll = { calls.append("didScroll") }
        let rows = makeRows(count: 100, height: 44)
        _ = session.prepare(rows, result: .searchMessages(([], nil, { _ in calls.append("loadMore") }), [], "query"))
        session.finishPlacement()

        session.didScroll(y: 3432, rect: scrollRect(offset: 3432))
        XCTAssertEqual(calls, ["didScroll"])
        calls.removeAll()

        session.didScroll(y: 3433, rect: scrollRect(offset: 3433))
        XCTAssertEqual(calls, ["loadMore", "didScroll"])
        calls.removeAll()

        session.didScroll(y: 3432, rect: scrollRect(offset: 3432))
        session.didScroll(y: 3433, rect: scrollRect(offset: 3433))
        XCTAssertEqual(calls, ["didScroll", "didScroll"])
    }

    func testUnchangedEntriesBuildZeroRecords() {
        let cache = InputContextLoomRecordCache()
        var builtIds: [String] = []
        let build: (InputContextEntry, String, CGFloat?, Int64?) -> InputContextLoomRecordCache.Record? = { _, id, _, _ in
            builtIds.append(id)
            return .init(value: .string(id), peer: nil, height: 40)
        }
        let original: [InputContextEntry] = [.hashtag("one", 0), .quickSearchHashtag("two", 1, nil)]
        let first = cache.rows(original, kind: "hashtags", build: build)
        XCTAssertEqual(builtIds.count, 2)
        builtIds.removeAll()

        let unchanged: [InputContextEntry] = [.hashtag("one", 1), .quickSearchHashtag("two", 2, nil)]
        let second = cache.rows(unchanged, kind: "hashtags", build: build)
        XCTAssertEqual(builtIds, [])
        XCTAssertEqual(first.value, second.value)

        let changed: [InputContextEntry] = [.hashtag("one", 1), .quickSearchHashtag("new", 2, nil), .hashtag("inserted", 3)]
        _ = cache.rows(changed, kind: "hashtags", build: build)
        XCTAssertEqual(builtIds, changed.dropFirst().map { String($0.stableId) })
    }

    func testInlinePageKeepsScrollWhileNewInlineQueryResetsIt() {
        let session = InputContextLoomSession(chatInteraction: nil) { _ in }
        XCTAssertTrue(session.prepare(makeRows(count: 10, height: 60), result: nil, loadInlinePage: {}, inlinePage: false))
        session.finishPlacement()
        XCTAssertFalse(session.prepare(makeRows(count: 20, height: 60), result: nil, loadInlinePage: {}, inlinePage: true))
        session.finishPlacement()
        XCTAssertTrue(session.prepare(makeRows(count: 20, height: 60), result: nil, loadInlinePage: {}, inlinePage: false))
    }

    func testInlineResultsPaginateThroughTheInlineLoader() {
        let session = InputContextLoomSession(chatInteraction: nil) { _ in }
        var calls: [String] = []
        session.onScroll = { calls.append("didScroll") }
        _ = session.prepare(makeRows(count: 100, height: 44), result: nil, loadInlinePage: { calls.append("loadMore") }, inlinePage: false)
        session.finishPlacement()

        session.didScroll(y: 3433, rect: scrollRect(offset: 3433))
        XCTAssertEqual(calls, ["loadMore", "didScroll"])
    }

    func testKeyboardScrollNotifiesWithoutPagingInSearchAndInlineResults() {
        for kind in ["searchMessages", "inline"] {
            let session = InputContextLoomSession(chatInteraction: nil) { _ in }
            var calls: [String] = []
            let load = { calls.append("loadMore") }
            session.onScroll = { calls.append("didScroll") }
            let rows = makeRows(count: 100, height: 44)
            let result: ChatPresentationInputQueryResult? = kind == "searchMessages" ? .searchMessages(([], nil, { _ in load() }), [], "query") : nil
            _ = session.prepare(rows, result: result, loadInlinePage: kind == "inline" ? load : nil)
            session.finishPlacement()
            session.didScroll(y: 3433, rect: scrollRect(offset: 3433), allowsPagination: false)
            XCTAssertEqual(calls, ["didScroll"], kind)
            session.didScroll(y: 3434, rect: scrollRect(offset: 3434))
            XCTAssertEqual(calls, ["didScroll", "loadMore", "didScroll"], kind)
        }
    }

    func testStickerRecordsIgnoreLegacyRandomIDs() {
        let cache = InputContextLoomRecordCache()
        let stickers = InputMediaStickersRow(entries: [], results: [], sizes: [], maxCount: 3)
        var builds = 0
        let build: (InputContextEntry, String, CGFloat?, Int64?) -> InputContextLoomRecordCache.Record? = { _, id, _, _ in
            builds += 1
            return .init(value: .string(id), peer: nil, height: 40)
        }
        let first = cache.rows([.sticker(stickers, 1)], kind: "stickers", build: build)
        let second = cache.rows([.sticker(stickers, 2)], kind: "stickers", build: build)
        XCTAssertEqual(builds, 1)
        XCTAssertEqual(first.value, second.value)
    }

    func testRepeatedInlineRowsReuseRecordsAndOnlyRebuildTheChangedWidget() {
        let bot = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(5))
        let first = widgetResult(id: "first")
        let second = widgetResult(id: "second")
        let collection = ChatContextResultCollection(botId: bot, peerId: bot, query: "q", geoPoint: nil, queryId: 1, nextOffset: nil, presentation: .list,
                                                     switchPeer: nil, webView: nil, results: [first, second], cacheTimeout: 0)
        let cache = InputContextLoomRecordCache()
        var built: [String] = []
        let build: (InputContextEntry, String, CGFloat?, Int64?) -> InputContextLoomRecordCache.Record? = { _, id, height, revision in
            built.append(id)
            return .init(value: .list([.string(id), .int(Int(revision ?? 0))]), peer: nil, height: height ?? 60, widget: true)
        }
        let initial = cache.rows([.contextResult(collection, first, 7), .contextResult(collection, second, 8)], kind: "inline", allowsWidgets: true, build: build)
        let initialIDs = built
        XCTAssertEqual(initialIDs.count, 2)
        built.removeAll()

        let repeated: [InputContextEntry] = [.contextResult(collection, first, 9), .contextResult(collection, second, 10)]
        let unchanged = cache.rows(repeated, kind: "inline", allowsWidgets: true, build: build)
        XCTAssertTrue(built.isEmpty)
        XCTAssertEqual(unchanged.value, initial.value)

        cache.widgetHeights.set(160, for: InputContextLoomWidgetHeights.key(collection, second))
        let updated = cache.rows(repeated, kind: "inline", allowsWidgets: true, build: build)
        XCTAssertEqual(built, Array(initialIDs.suffix(1)))
        XCTAssertEqual(updated.value, initial.value)
    }

    func testMediaNamesRoundTripCellKeys() {
        let name = InputContextLoomMedia.name("-1000:3", revision: -42)
        XCTAssertEqual(InputContextLoomMedia.key(name), "-1000:3")
        XCTAssertNotEqual(name, InputContextLoomMedia.name("-1000:3", revision: 7))
        XCTAssertNil(InputContextLoomMedia.key("inputContextClue:5:0"))
        XCTAssertNil(InputContextLoomMedia.key("inputContext:hash"))
        XCTAssertEqual(InputContextLoomMedia.key(InputContextLoomMedia.widgetName("-1000")), "-1000")
        XCTAssertNotEqual(InputContextLoomMedia.widgetName("-1000"), InputContextLoomMedia.name("-1000"))
    }

    func testUnsavedQuickReplyHasAStableIdFromItsShortcut() {
        let peerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(1))
        let message = Message(stableId: 1, stableVersion: 0, id: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 1), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 0, flags: [], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: nil, text: "Hello", attributes: [], media: [], peers: SimpleDictionary(), associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
        let unsaved = InputContextEntry.shortcut(.init(id: nil, shortcut: "hello", topMessage: EngineMessage(message), totalCount: 1), "", 0)
        XCTAssertEqual(unsaved.stableId, unsaved.stableId)
        let saved = InputContextEntry.shortcut(.init(id: 42, shortcut: "hello", topMessage: EngineMessage(message), totalCount: 1), "", 0)
        XCTAssertEqual(saved.stableId, 42)
    }

    func testAnimatedClueNamesCarryTheFile() {
        let first = clueFile(1)
        let second = clueFile(2)
        let name = InputContextLoomMedia.clueName("-5:0", file: first)
        XCTAssertNotEqual(name, InputContextLoomMedia.clueName("-5:0", file: second))
        XCTAssertEqual(InputContextLoomMedia.clue(name)?.key, "-5:0")
        XCTAssertEqual(InputContextLoomMedia.clue(name)?.file, InputContextLoomMedia.clueFile(first))
        XCTAssertNil(InputContextLoomMedia.clue("inputContextClue:-5:0"))
        XCTAssertNil(InputContextLoomMedia.key(name))
    }

    func testWidgetCellRequiresAWidgetRowAndAllowedMiniApps() {
        let suite = "InputContextLoomLockdown-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        LockdownMode.defaults = defaults
        defer {
            defaults.removePersistentDomain(forName: suite)
            LockdownMode.defaults = .standard
        }
        let result = widgetResult()
        let session = InputContextLoomSession(chatInteraction: nil) { _ in }

        _ = session.prepare(.init(value: .list([]), kind: "inline", entries: [:], peers: [], heights: [60], widgetIds: ["7"]), result: nil)
        XCTAssertNotNil(session.widget(for: "7", result: result))
        XCTAssertNil(session.widget(for: "8", result: result))

        LockdownMode.isEnabled = true
        LockdownMode.setRule(.never, for: .miniApps)
        XCTAssertFalse(InputContextLoomLibrary.allowsWidgets)
        XCTAssertNil(session.widget(for: "7", result: result))
        LockdownMode.isEnabled = false

        _ = session.prepare(.init(value: .list([]), kind: "inline", entries: [:], peers: [], heights: [60]), result: nil)
        XCTAssertNil(session.widget(for: "7", result: result))
    }

    func testReportedWidgetHeightOutlivesARecordRebuildUntilThePanelClears() {
        let suite = "InputContextLoomWidgetHeight-\(UUID().uuidString)"
        LockdownMode.defaults = UserDefaults(suiteName: suite)!
        defer {
            UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
            LockdownMode.defaults = .standard
        }
        let result = widgetResult()
        let bot = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(5))
        let collection = ChatContextResultCollection(botId: bot, peerId: bot, query: "q", geoPoint: nil, queryId: 1, nextOffset: nil, presentation: .list,
                                                     switchPeer: nil, webView: nil, results: [result], cacheTimeout: 0)
        let cache = InputContextLoomRecordCache()
        let session = InputContextLoomSession(chatInteraction: nil, widgetHeights: cache.widgetHeights) { _ in }
        let entry = InputContextEntry.contextResult(collection, result, 7)
        _ = session.prepare(.init(value: .list([]), kind: "inline", entries: ["7": entry], peers: [], heights: [60], widgetIds: ["7"]), result: nil)

        session.widgetReported("7", height: 180)
        let key = InputContextLoomWidgetHeights.key(collection, result)
        XCTAssertEqual(cache.widgetHeights.height(key), 180)

        cache.clear()
        XCTAssertEqual(cache.widgetHeights.height(key), 180)

        LockdownMode.isEnabled = true
        LockdownMode.setRule(.never, for: .miniApps)
        session.widgetReported("7", height: 40)
        XCTAssertEqual(cache.widgetHeights.height(key), 180)
        LockdownMode.isEnabled = false

        session.clear()
        XCTAssertNil(cache.widgetHeights.height(key))
    }

    private func widgetResult(id: String = "w") -> ChatContextResult {
        let widget = TelegramMediaWidget(width: 300, height: 0, payload: Data())
        return .externalReference(.init(queryId: 1, id: id, type: "article", title: "Widget", description: nil, url: nil,
                                        content: nil, thumbnail: nil,
                                        message: .widget(media: widget, caption: "", entities: nil, replyMarkup: nil)))
    }

    private func clueFile(_ id: Int64) -> TelegramMediaFile {
        TelegramMediaFile(fileId: MediaId(namespace: 0, id: id), partialReference: nil, resource: LocalFileMediaResource(fileId: id), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "application/x-tgsticker", size: nil, attributes: [], alternativeRepresentations: [])
    }

    private func makeRows(count: Int, height: CGFloat) -> InputContextLoomRows {
        .init(value: .list([]), kind: "searchMessages", entries: [:], peers: [], heights: Array(repeating: height, count: count))
    }

    private func scrollRect(offset: CGFloat, documentHeight: CGFloat = 4400) -> CGRect {
        CGRect(x: 0, y: offset + 220, width: 400, height: documentHeight)
    }
}
