import XCTest
import AppKit
import ChatHistoryModel
import Postbox
import TelegramCore
import ChatCore
import ChatDrawnRows
import ColorPalette
import LoomCore
import LoomUI
import HostedRows
import TelegramTheme
import ThemeSettings
import LoomAppKit; import FoundationUtils; import Colors
@testable import ChatUI
import LoomCompiler

private final class FlowStickItem: ChatHistoryStickItem {
    private let fixedHeight: CGFloat
    required init(_ initialSize: NSSize) { self.fixedHeight = initialSize.height; super.init(initialSize) }
    override var height: CGFloat { fixedHeight }
}

private final class FlowRowItem: HostedRowItem {
    private let idValue: Int
    private let fixedHeight: CGFloat
    init(id: Int, height: CGFloat) { self.idValue = id; self.fixedHeight = height; super.init(NSMakeSize(320, height)) }
    override var stableId: AnyHashable { idValue }
    override var height: CGFloat { fixedHeight }
}

private final class FlowTopicItem: ChatHistoryStickItem {}

private final class FlippedHostView: NSView {
    override var isFlipped: Bool { true }
}

final class ChatLoomHistoryTierBFlowTests: XCTestCase {
    fileprivate static func rows(heights: [CGFloat], offset: CGFloat, viewport: CGFloat = 400, listTop: CGFloat = 0) -> ChatLoomHistoryRows {
        var offsets: [CGFloat] = [], y: CGFloat = 0
        for height in heights { offsets.append(y); y += height }
        return ChatLoomHistoryRows(offsets: offsets, heights: heights, listTop: listTop, scrollOffset: offset, viewportHeight: viewport, maxScrollOffset: max(0, listTop + y - viewport))
    }

    private func headers(_ tops: [(row: Int, top: CGFloat)], height: CGFloat = 30) -> [ChatLoomStickyHeaderLayout.Header] {
        tops.map { .init(row: $0.row, id: AnyHashable($0.row), top: $0.top, height: height) }
    }

    func testEdgeInsertionAcrossCollectionLimitPublishesFullSnapshot() throws {
        var source = URL(fileURLWithPath: #filePath)
        for _ in 0 ..< 3 { source.deleteLastPathComponent() }
        source.appendPathComponent("Sources/ChatUI/Loom/chat.history.list.loomb")
        let runtime = LoomRuntime(document: try Document(data: LoomScreenBuild.binary(at: source, profile: .telegram)), trust: .app)
        let row: (Int) -> Value = { .record(LoomRecord(["k": .int($0), "h": .double(40)])) }
        let original = (0 ..< (VM.collectionLimit - 1)).map(row)
        let inserted = [row(-2), row(-1)]
        runtime.set("rows", .list(original))
        _ = runtime.flush()

        let atLimit = [inserted[1]] + original
        XCTAssertEqual(ChatLoomHistoryList.publishRows(to: runtime, updates: [.insert(at: 0, record: inserted[1])], expectedCount: atLimit.count) { atLimit }, atLimit)
        XCTAssertEqual(runtime.value(of: "rows"), .list(atLimit))

        runtime.set("rows", .list(original))
        _ = runtime.flush()
        let expected = inserted + original
        XCTAssertEqual(ChatLoomHistoryList.publishRows(to: runtime, updates: [.insert(at: 0, record: inserted[0]), .insert(at: 1, record: inserted[1])], expectedCount: expected.count) { expected }, expected)
        XCTAssertEqual(runtime.value(of: "rows"), .list(expected))
        _ = runtime.flush()
        XCTAssertEqual(runtime.lazyForEaches.first?.rowCount, expected.count)
    }

    func testNewestRangeStickyHeaderLayoutAndReportedYOverscroll() {
        let uniform = Array(repeating: CGFloat(100), count: 10)
        XCTAssertEqual(Self.rows(heights: uniform, offset: 600).newestRange(intersecting: 0 ... 400), NSMakeRange(0, 4))
        XCTAssertEqual(Self.rows(heights: uniform, offset: 250).newestRange(intersecting: 0 ... 400), NSMakeRange(3, 5))
        XCTAssertEqual(Self.rows(heights: uniform, offset: 200).newestRange(intersecting: 120 ... 400), NSMakeRange(4, 3))
        XCTAssertEqual(Self.rows(heights: uniform, offset: 200).newestRange(intersecting: -1 ... 401), NSMakeRange(3, 6))
        XCTAssertEqual(Self.rows(heights: uniform, offset: 300).newestRange(intersecting: 0 ... 400), NSMakeRange(3, 4))

        let pinned = ChatLoomStickyHeaderLayout.make(headers([(9, -200), (5, 300)]), bottom: 900, viewport: 400, inset: 50)
        XCTAssertTrue(pinned.map(\.row) == [9, 5] && pinned[0].y == 50 && pinned[0].floating && pinned[1].y == 300 && !pinned[1].floating)
        XCTAssertEqual(ChatLoomStickyHeaderLayout.make(headers([(9, -200), (5, 60)]), bottom: 900, viewport: 400, inset: 50)[0].y, 30)
        let pushed = ChatLoomStickyHeaderLayout.make(headers([(9, -200), (5, 20)]), bottom: 900, viewport: 400, inset: 50)
        XCTAssertTrue(pushed[0].y == -10 && pushed[1].y == 50)
        let top = ChatLoomStickyHeaderLayout.make(headers([(9, 80), (5, 500)]), bottom: 900, viewport: 400, inset: 50)
        XCTAssertTrue(top.count == 1 && top[0].y == 80 && !top[0].floating)
        XCTAssertEqual(ChatLoomStickyHeaderLayout.make(headers([(3, -500)]), bottom: 60, viewport: 400, inset: 50)[0].y, 30)

        let stacked = ChatLoomStickyHeaderLayout.stacked(primary: headers([(9, -300)]), secondary: headers([(7, -100)], height: 24), bottom: 900, viewport: 400, inset: 0)
        XCTAssertTrue(stacked.primary[0].y == 0 && stacked.secondary[0].y == 30 && stacked.secondary[0].offsetBy == AnyHashable(9))
        var tie = ChatLoomStickyHeaderLayout(row: 7, id: AnyHashable("sec"), naturalY: -100, sectionEnd: 300, height: 24, inset: 10)
        tie.yield(to: [ChatLoomStickyHeaderLayout(row: 1, id: AnyHashable("first"), naturalY: -200, sectionEnd: 300, height: 30, inset: 10), ChatLoomStickyHeaderLayout(row: 2, id: AnyHashable("second"), naturalY: -190, sectionEnd: 300, height: 30, inset: 10)])
        XCTAssertTrue(tie.y == 40 && tie.offsetBy == AnyHashable("first"))

        var states: [[Int]] = []
        for offset in stride(from: CGFloat(0), through: 660, by: 110) {
            let g = Self.rows(heights: [30, 500, 30, 500], offset: offset)
            states.append(ChatLoomStickyHeaderLayout.make(headers([3, 1].map { ($0, g.top(newest: $0)) }), bottom: g.bottom, viewport: g.viewportHeight, inset: 0).filter { $0.shown && $0.floating }.map(\.row))
        }
        XCTAssertTrue(states.first == [] && states.contains([3]) && states.last == [1])

        let typed: [HostedRowItem] = [HostedRowItem(.zero, stableId: 0), FlowStickItem(.zero), FlowTopicItem(.zero), HostedRowItem(.zero, stableId: 3), FlowStickItem(.zero)]
        XCTAssertEqual(ChatLoomStickyHeaderLayout.stickRows(in: typed, of: FlowStickItem.self), [1, 4])
        XCTAssertEqual(ChatLoomStickyHeaderLayout.stickRows(in: typed, of: FlowTopicItem.self), [2])

        let heights = (0 ..< 300).map { $0.isMultiple(of: 7) ? CGFloat.zero : 30 }
        let items = heights.indices.map { HostedRowItem(.zero, stableId: $0) }
        for step in [1, 50] {
            let indices = Array(stride(from: 0, to: items.count, by: step))
            for offset in stride(from: CGFloat(-100), through: heights.reduce(0, +) + 100, by: 100) {
                let g = Self.rows(heights: heights, offset: offset, viewport: 100, listTop: 20)
                let all = indices.reversed().map { ChatLoomStickyHeaderLayout.Header(row: $0, id: items[$0].stableId, top: g.top(newest: $0), height: g.height(newest: $0)) }
                let windowed = ChatLoomStickyHeaderLayout.headers(rows: indices, items: items, geometry: g)
                XCTAssertEqual(ChatLoomStickyHeaderLayout.make(windowed, bottom: g.bottom, viewport: 100, inset: 16), ChatLoomStickyHeaderLayout.make(all, bottom: g.bottom, viewport: 100, inset: 16))
            }
        }

        let os = ChatLoomHistoryModel.reportedY(distance: 0, minimum: -50, current: -55)
        XCTAssertEqual(os, -55)
        let scrolled = ChatLoomHistoryModel.reportedY(distance: 30, minimum: -50, current: os)
        XCTAssertEqual(scrolled, -20)
        XCTAssertEqual(ChatLoomHistoryModel.reportedY(distance: 0, minimum: -50, current: scrolled), -50)
        XCTAssertEqual(ChatLoomHistoryModel.reportedY(distance: 250, minimum: -50, current: 200), 200)
    }

    func testMountedStickyHeadersOnlyCatchTheirInteractiveElements() throws {
        let outer = FlippedHostView(frame: NSMakeRect(0, 0, 300, 300))
        let host = FlippedHostView(frame: outer.bounds)
        outer.addSubview(host)
        let context = LoomUIContext(theme: .light, localize: { $0 })
        let history = LoomView(document: try LoomCompiler.compile("Spacer()"), context: context, frame: host.bounds, trust: .app)
        host.addSubview(history)
        let doc = try LoomCompiler.compile("Rect().frame(width: 60, height: 20).offset(x: 100, y: 5).onTap { emit(\"date\") }")
        let topic = LoomView(document: doc, context: context, frame: NSMakeRect(0, 0, 300, 30), trust: .app)
        let date = LoomView(document: doc, context: context, frame: NSMakeRect(0, 0, 300, 30), trust: .app)
        topic.passesThroughNonInteractive = true; date.passesThroughNonInteractive = true
        history.slideViewport(by: 15, duration: 10, timing: CAMediaTimingFunction(name: .linear))
        let historyLayer = try XCTUnwrap(history.layer)
        let key = try XCTUnwrap(historyLayer.animationKeys()?.first { $0.hasPrefix(LoomView.viewportSlidePrefix) })
        let start = historyLayer.convertTime(try XCTUnwrap(historyLayer.animation(forKey: key)).beginTime, to: nil)

        ChatLoomHistoryStickyHeaders.mountView(date, above: history, history: history)
        ChatLoomHistoryStickyHeaders.mountView(topic, above: history, history: history)
        XCTAssertEqual(host.subviews.map(ObjectIdentifier.init), [history, topic, date].map(ObjectIdentifier.init))
        XCTAssertTrue(host.hitTest(NSMakePoint(10, 10)) === history && host.hitTest(NSMakePoint(120, 15)) === date)
        for header in [topic, date] {
            let layer = try XCTUnwrap(header.layer)
            XCTAssertEqual(layer.convertTime(try XCTUnwrap(layer.animation(forKey: key)).beginTime, to: nil), start, accuracy: 0.000_001)
        }
    }
}

extension ChatHistoryMediaModeTests {
    func testStickyHeadersKeepUnstickingHeaderMountedAndSkipStableCacheDuringGlide() throws {
        UITestBootstrap.install()
        var source = URL(fileURLWithPath: #filePath)
        for _ in 0 ..< 3 { source.deleteLastPathComponent() }
        let document = try Document(data: LoomScreenBuild.binary(at: source.appendingPathComponent("Sources/ChatUI/Loom/chat.history.list.drawn.loomb"), profile: .telegram), limits: .bundled)
        let presentation = generateTheme(palette: dayClassicPalette, cloudTheme: nil, bubbled: true, fontSize: 13, wallpaper: ThemeWallpaper())
        let owner = ChatLoomDrawnRows(textOffset: 0, shape: .direct, options: .init(measures: false))
        let account = try sharedCardAccount()
        let peer = PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(811))
        let interaction = ChatInteraction(chatLocation: .peer(peer), context: account, mode: .history)
        func date(_ id: Int32) throws -> ChatLoomHistoryDateItem {
            let index = MessageIndex(id: MessageId(peerId: peer, namespace: Namespaces.Message.Cloud, id: id), timestamp: 1_800_000_000 + id)
            return try XCTUnwrap(ChatLoomHistorySeparatorItem.make(NSSize(width: 320, height: 30), entry: .DateEntry(index, .bubble, presentation, ChatHistoryEntryData()), interaction: interaction, presentation: presentation) as? ChatLoomHistoryDateItem)
        }
        var context = LoomUIContext(theme: .light, localize: { $0 })
        context.libraries = context.libraries.merged(with: LoomLibraries.rowData(owner))
        let view = LoomView(document: document, context: context, initialState: ["rows": .list([])], frame: NSRect(x: 0, y: 0, width: 320, height: 400), trust: .app, startsSources: false, rendersInitially: false, hostTextRegistry: owner.registry)
        view.structuralAnimation = 0
        let list = ChatLoomHistoryList(attaching: view, presentation: presentation, owner: owner, context: nil)
        XCTAssertTrue(list.bindAttached())
        let firstDate = try date(1)
        let items: [HostedRowItem] = (0 ..< 20).map { $0 == 13 ? firstDate : FlowRowItem(id: $0, height: 80) }
        list.set(newestFirst: items, animated: false, drawnWidth: .init(points: 320, epoch: 1, isSettled: true))
        let window = NSWindow(contentRect: view.bounds, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let viewport = FlippedHostView(frame: view.bounds); viewport.addSubview(view)
        window.contentView = viewport; window.orderFrontRegardless(); defer { window.close() }

        let contentLayer = try XCTUnwrap(view.scrollContentLayers(of: try XCTUnwrap(list.scrollElement)).first ?? view.layer)
        let now = CACurrentMediaTime()
        let glide = ChatLoomHistoryStickyHeaders.GlidePath(times: [now, now + 0.25, now + 0.5], offsets: [200, 100, 0], content: contentLayer)
        let headers = ChatLoomHistoryStickyHeaders(); headers.setClasses(primary: ChatLoomHistoryDateItem.self, secondary: nil)
        let geometry = ChatLoomHistoryTierBFlowTests.rows(heights: items.reversed().map(\.height), offset: 400, viewport: 400)
        headers.layout(items: items, geometry: geometry, list: list, glide: glide)
        let floating = try XCTUnwrap(viewport.subviews.last as? LoomView)
        XCTAssertTrue(viewport.subviews.count == 2 && floating !== view && floating.layer?.animation(forKey: "stickGlide") != nil)
        headers.layout(items: items, geometry: geometry, list: list, glide: nil)
        XCTAssertEqual(viewport.subviews, [view])

        let pinnedDate = try date(2)
        let pinnedItems: [HostedRowItem] = (0 ..< 20).map { $0 == 16 ? pinnedDate : FlowRowItem(id: 100 + $0, height: 80) }
        let pinnedHeaders = ChatLoomHistoryStickyHeaders(); pinnedHeaders.setClasses(primary: ChatLoomHistoryDateItem.self, secondary: nil)
        let pinnedGeo = ChatLoomHistoryTierBFlowTests.rows(heights: pinnedItems.reversed().map(\.height), offset: 400, viewport: 400)
        pinnedHeaders.layout(items: pinnedItems, geometry: pinnedGeo, list: list, glide: glide)
        pinnedHeaders.layout(items: pinnedItems, geometry: ChatLoomHistoryTierBFlowTests.rows(heights: pinnedItems.reversed().map(\.height), offset: 402, viewport: 400), list: list, glide: glide)
        XCTAssertFalse(pinnedHeaders.scrolledWithinLayout(scrollOffset: 403, maxScrollOffset: pinnedGeo.maxScrollOffset, count: pinnedItems.count))
        pinnedHeaders.layout(items: pinnedItems, geometry: ChatLoomHistoryTierBFlowTests.rows(heights: pinnedItems.reversed().map(\.height), offset: 403, viewport: 400), list: list, glide: nil)
        XCTAssertTrue(pinnedHeaders.scrolledWithinLayout(scrollOffset: 404, maxScrollOffset: pinnedGeo.maxScrollOffset, count: pinnedItems.count))
    }
}
