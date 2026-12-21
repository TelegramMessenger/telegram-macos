import AppKit
import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram
@_spi(LoomBench) import LoomUI
@testable import NewsUI

private final class FixtureRow: NewsRow {
    private let fixedHeight: CGFloat

    init(_ id: String, height: CGFloat) {
        fixedHeight = height
        super.init(NSSize(width: 600, height: height), stableId: id)
        _ = makeSize(600)
    }

    override var height: CGFloat { fixedHeight }
}

final class NewsFeedListMergeHoldTests: XCTestCase {
    private final class Reader {
        let window: NSWindow
        let view: LoomView
        let list: NewsFeedList
        let scroll: Element

        init(rows: [FixtureRow], height: CGFloat = 755) throws {
            NewsTestTheme.install()
            LoomView.framesIgnoreOcclusion = true
            let list = NewsFeedList(scope: 0, scrollId: "feed0", surface: NewsLoomSurface())
            let libraries = LoomTelegramLibraries.registry()
            libraries.declare(LoomLibrary(name: "newsFixture", summary: "", functions: [LoomFunction("height", ["key"], kind: .pure, summary: "")]))
            libraries.implement("newsFixture.height") { [weak list] args in
                .double(Double(args[0].asInt.flatMap { list?.rows.row(forKey: $0)?.height } ?? 0))
            }
            libraries.implementSource("newsList.rows") { [weak list] _, call, update in
                list?.subscribe(view: call.origin as? LoomView, update: update) ?? {}
            }
            let source = """
            import newsList
            import newsFixture

            state rows = [] from newsList.rows(0)

            ScrollView {
                List(spacing: 0) {
                    for row in rows key row.key {
                        Rect().frame(height: newsFixture.height(row.key)).fillWidth().id("news_row_\\(row.key)")
                    }
                }.fillWidth()
            }.fillWidth().fillHeight().id("feed0")
            """
            let document = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app)
            var context = LoomUIContext(theme: .light, localize: { $0 })
            context.libraries = libraries
            let frame = NSRect(x: 0, y: 0, width: 620, height: height)
            window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            view = LoomView(document: document, frame: frame, native: context, trust: .app)
            window.contentView?.addSubview(view)
            self.list = list
            list.merge(NewsFeedUpdate(deleted: [], inserted: rows.enumerated().map { ($0.offset, $0.element as NewsRow) }, updated: [], scroll: .keep))
            view.updateNow()
            scroll = try XCTUnwrap(view.scrollElement(id: "feed0"))
        }

        deinit { window.close() }

        var glides: Bool {
            view.scrollContentLayers(of: scroll).first?.animation(forKey: LoomView.glideAnimationKey) != nil
        }

        func readingRow() -> (id: AnyHashable, top: CGFloat)? {
            guard let visible = view.scrollPosition(of: scroll), let lazy = newsLazyList(in: view, scroll: scroll),
                  let first = view.runtime.lazyIndex(of: visible.key, in: lazy, hint: nil) else { return nil }
            let offsets = lazy.rowOffsets
            let heights = lazy.rowHeightList
            let line = scroll.frame.height / 3
            var index = first
            while index < offsets.count, index < heights.count {
                let top = visible.offset + offsets[index] - offsets[first]
                if top + heights[index] > line {
                    guard let slots = lazy.lazyRows, index < slots.count, let row = slots[index], let key = view.runtime.rowKey(of: row)?.asInt,
                          let item = list.rows.row(forKey: key) else { return nil }
                    return (item.stableId, top)
                }
                index += 1
            }
            return nil
        }

        func frame() {
            let deadline = Date(timeIntervalSinceNow: 1.0 / 120)
            while Date() < deadline { _ = RunLoop.current.run(mode: .default, before: deadline) }
            view.stepGlideReplay(1.0 / 120)
        }

        func frames(_ count: Int) {
            for _ in 0 ..< count { frame() }
        }

        func wheel(_ delta: Int32, phase: Int64 = 0, momentum: Int64 = 0) throws {
            let event = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: delta, wheel2: 0, wheel3: 0))
            event.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
            event.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
            event.setIntegerValueField(.scrollWheelEventMomentumPhase, value: momentum)
            let time = CACurrentMediaTime()
            event.timestamp = CGEventTimestamp(time * 1e9)
            var converted = try XCTUnwrap(NSEvent(cgEvent: event))
            if abs(converted.timestamp - time) > 0.001 {
                var info = mach_timebase_info()
                mach_timebase_info(&info)
                event.timestamp = CGEventTimestamp(time * 1e9 * Double(info.denom) / Double(info.numer))
                converted = try XCTUnwrap(NSEvent(cgEvent: event))
            }
            view.scrollWheel(with: converted, scrolling: scroll)
        }

        func settle(at offset: CGFloat) {
            view.scroll(scroll, toOffset: offset, animated: false)
            view.updateNow()
            frames(30)
        }
    }

    private static func rows(_ prefix: String, count: Int) -> [FixtureRow] {
        (0 ..< count).map { FixtureRow("\(prefix)\($0)", height: 220 + CGFloat(($0 * 137) % 420)) }
    }

    private static func prepend(_ prefix: String, count: Int) -> NewsFeedUpdate {
        NewsFeedUpdate(deleted: [], inserted: rows(prefix, count: count).enumerated().map { ($0.offset, $0.element as NewsRow) }, updated: [], scroll: .saveVisible)
    }

    func testNewPostsWaitWhileTheFingersRestOnTheTrackpadAfterTheGlideEnds() throws {
        let reader = try Reader(rows: Self.rows("old", count: 300))
        reader.settle(at: 1400)
        try reader.wheel(0, phase: 128)
        reader.frame()
        for index in 0 ..< 8 {
            try reader.wheel(30, phase: index == 0 ? 1 : 2)
            reader.frame()
        }
        try reader.wheel(0, phase: 4)
        reader.frame()
        XCTAssertTrue(reader.glides)
        reader.list.merge(Self.prepend("new", count: 60))
        XCTAssertEqual(reader.list.count, 300, "new posts wait for the glide")
        var waited = 0
        while reader.glides, waited < 600 {
            reader.frame()
            waited += 1
        }
        XCTAssertFalse(reader.glides)
        try reader.wheel(0, phase: 128)
        let reading = try XCTUnwrap(reader.readingRow())
        reader.frames(72)
        XCTAssertEqual(reader.list.count, 300, "the fingers came down as the glide ended: the posts keep waiting while they rest")
        try reader.wheel(0, phase: 8)
        reader.frames(30)
        XCTAssertEqual(reader.list.count, 360, "the lift lets them in")
        let after = try XCTUnwrap(reader.readingRow())
        XCTAssertEqual(after.id, reading.id)
        XCTAssertEqual(after.top, reading.top, accuracy: 0.5)
    }

    func testNewPostsWaitForTheLiftDuringAPausedDrag() throws {
        let reader = try Reader(rows: Self.rows("old", count: 300))
        reader.settle(at: 1400)
        try reader.wheel(0, phase: 128)
        reader.frame()
        for index in 0 ..< 10 {
            try reader.wheel(8, phase: index == 0 ? 1 : 2)
            reader.frame()
        }
        reader.list.merge(Self.prepend("new", count: 60))
        XCTAssertEqual(reader.list.count, 300, "new posts wait for the drag")
        reader.frames(60)
        XCTAssertEqual(reader.list.count, 300, "a paused drag keeps the fingers on the feed")
        for _ in 0 ..< 5 {
            try reader.wheel(2, phase: 2)
            reader.frame()
        }
        reader.frames(40)
        let reading = try XCTUnwrap(reader.readingRow())
        try reader.wheel(0, phase: 4)
        reader.frames(30)
        XCTAssertFalse(reader.glides, "a lift after a rest does not fling")
        XCTAssertEqual(reader.list.count, 360)
        let after = try XCTUnwrap(reader.readingRow())
        XCTAssertEqual(after.id, reading.id)
        XCTAssertEqual(after.top, reading.top, accuracy: 0.5)
    }

    func testAMergeThatAnchorsTheFeedDoesNotReadAsAFling() throws {
        let reader = try Reader(rows: Self.rows("old", count: 300))
        reader.settle(at: 1400)
        let before = reader.scroll.scrollOffset.y
        let reading = try XCTUnwrap(reader.readingRow())
        reader.list.merge(Self.prepend("new", count: 60))
        XCTAssertEqual(reader.list.count, 360)
        XCTAssertGreaterThan(reader.scroll.scrollOffset.y - before, 10000, "the anchor moved the offset by the inserted height")
        let after = try XCTUnwrap(reader.readingRow())
        XCTAssertEqual(after.id, reading.id)
        XCTAssertEqual(after.top, reading.top, accuracy: 0.5)
        reader.list.merge(Self.prepend("newer", count: 26))
        XCTAssertEqual(reader.list.count, 386, "nothing moves on screen, so the next posts land at once instead of waiting for a fling that never happened")
    }
}
