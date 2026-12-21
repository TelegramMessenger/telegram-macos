import AppKit
import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram
@_spi(LoomBench) import LoomUI
@testable import NewsUI

private final class TouchStopRow: NewsRow {
    private let fixedHeight: CGFloat

    init(_ id: String, height: CGFloat) {
        fixedHeight = height
        super.init(NSSize(width: 600, height: height), stableId: id)
        _ = makeSize(600)
    }

    override var height: CGFloat { fixedHeight }
}

final class NewsFeedListTouchStopTests: XCTestCase {
    private final class Reader {
        let window: NSWindow
        let view: LoomView
        let list: NewsFeedList
        let scroll: Element
        let point: CGPoint

        init(rows: [TouchStopRow], height: CGFloat = 755) throws {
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

            ZStack(alignment: .topLeading) {
                ZStack(alignment: .topLeading) {
                    ScrollView {
                        List(spacing: 0) {
                            for row in rows key row.key {
                                Rect().frame(height: newsFixture.height(row.key)).fillWidth().id("news_row_\\(row.key)")
                            }
                        }.fillWidth()
                    }.fillWidth().fillHeight().id("feed0")
                }.fillWidth().fillHeight().id("readerPage0")
            }.fillWidth().fillHeight().clip().onSwipeDrag(leading: true, trailing: true) { emit("tabSwipe", phase) }.id("readerPages")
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
            let rect = view.rect(of: scroll)
            point = CGPoint(x: rect.midX, y: rect.midY)
        }

        deinit { window.close() }

        var glides: Bool {
            view.scrollContentLayers(of: scroll).first?.animation(forKey: LoomView.glideAnimationKey) != nil
        }

        var shown: CGFloat {
            guard let content = view.scrollContentLayers(of: scroll).first else { return scroll.scrollOffset.y }
            return -(content.presentation()?.position.y ?? content.position.y)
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
            view.scrollWheel(with: converted, at: point)
        }

        func settle(at offset: CGFloat) {
            view.scroll(scroll, toOffset: offset, animated: false)
            view.updateNow()
            frames(30)
        }

        func flingWithSystemMomentum(momentumFrames: Int) throws {
            try wheel(0, phase: 128)
            frame()
            for index in 0 ..< 8 {
                try wheel(-60, phase: index == 0 ? 1 : 2)
                frame()
            }
            try wheel(0, phase: 4)
            XCTAssertTrue(glides)
            try wheel(-50, momentum: 1)
            for _ in 0 ..< momentumFrames {
                frame()
                try wheel(-40, momentum: 2)
            }
        }
    }

    private static func rows(_ prefix: String, count: Int) -> [TouchStopRow] {
        (0 ..< count).map { TouchStopRow("\(prefix)\($0)", height: 220 + CGFloat(($0 * 137) % 420)) }
    }

    private static func prepend(_ prefix: String, count: Int) -> NewsFeedUpdate {
        NewsFeedUpdate(deleted: [], inserted: rows(prefix, count: count).enumerated().map { ($0.offset, $0.element as NewsRow) }, updated: [], scroll: .saveVisible)
    }

    func testTwoFingersThatStopAFlingLeaveTheFeedWhereItWasShown() throws {
        let reader = try Reader(rows: Self.rows("old", count: 400))
        reader.settle(at: 1400)
        try reader.flingWithSystemMomentum(momentumFrames: 30)
        try reader.wheel(0, momentum: 3)
        try reader.wheel(0, phase: 128)
        let model = reader.scroll.scrollOffset.y
        let shown = reader.shown
        let reading = try XCTUnwrap(reader.readingRow())
        reader.frames(12)
        try reader.wheel(0, phase: 8)
        reader.frames(60)
        let after = try XCTUnwrap(reader.readingRow())
        XCTAssertEqual(after.id, reading.id, "the post under the fingers stays")
        XCTAssertEqual(after.top, reading.top, accuracy: 0.5)
        XCTAssertEqual(reader.scroll.scrollOffset.y, model, accuracy: 0.5, "the lift does not replay the system momentum the glide absorbed")
        XCTAssertEqual(reader.shown, shown, accuracy: 0.5)
        XCTAssertFalse(reader.glides, "and does not fling again")
    }

    func testFingersThatTouchDuringTheGlideStopItAtTheTouch() throws {
        let reader = try Reader(rows: Self.rows("old", count: 400))
        reader.settle(at: 1400)
        try reader.flingWithSystemMomentum(momentumFrames: 6)
        XCTAssertTrue(reader.glides)
        try reader.wheel(0, phase: 128)
        XCTAssertFalse(reader.glides, "the touch stops the glide even though the swipe area waits for a direction")
        let model = reader.scroll.scrollOffset.y
        let reading = try XCTUnwrap(reader.readingRow())
        for _ in 0 ..< 4 {
            reader.frame()
            try reader.wheel(-30, momentum: 2)
        }
        try reader.wheel(0, momentum: 3)
        reader.frames(20)
        try reader.wheel(0, phase: 8)
        reader.frames(60)
        let after = try XCTUnwrap(reader.readingRow())
        XCTAssertEqual(after.id, reading.id)
        XCTAssertEqual(after.top, reading.top, accuracy: 0.5)
        XCTAssertEqual(reader.scroll.scrollOffset.y, model, accuracy: 0.5)
    }

    func testNewPostsWaitWhileTheFingersRestOnTheReaderSwipeArea() throws {
        let reader = try Reader(rows: Self.rows("old", count: 300))
        reader.settle(at: 1400)
        try reader.flingWithSystemMomentum(momentumFrames: 4)
        try reader.wheel(0, momentum: 3)
        try reader.wheel(0, phase: 128)
        let reading = try XCTUnwrap(reader.readingRow())
        reader.list.merge(Self.prepend("new", count: 60))
        reader.frames(72)
        XCTAssertEqual(reader.list.count, 300, "the fingers rest on the feed, so the posts wait")
        try reader.wheel(0, phase: 8)
        reader.frames(30)
        XCTAssertEqual(reader.list.count, 360, "the lift lets them in")
        let after = try XCTUnwrap(reader.readingRow())
        XCTAssertEqual(after.id, reading.id)
        XCTAssertEqual(after.top, reading.top, accuracy: 0.5)
    }
}
