import Foundation
import UITestSupport
import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram
import LoomUI
import NewsRules
@testable import NewsUI

final class NewsFixtureRow: NewsRow {
    private let fixedHeight: CGFloat

    init(_ id: String, height: CGFloat) {
        fixedHeight = height
        super.init(NSSize(width: 600, height: height), stableId: id)
        _ = makeSize(600)
    }

    override var height: CGFloat { fixedHeight }

    static func rows(_ prefix: String, count: Int) -> [NewsFixtureRow] {
        (0 ..< count).map { NewsFixtureRow("\(prefix)\($0)", height: 220 + CGFloat(($0 * 137) % 420)) }
    }

    static func prepend(_ prefix: String, count: Int) -> NewsFeedUpdate {
        NewsFeedUpdate(deleted: [], inserted: rows(prefix, count: count).enumerated().map { ($0.offset, $0.element as NewsRow) }, updated: [], scroll: .saveVisible)
    }
}

final class NewsFeedReader {
    private let stage: NewsFeedStage
    let list: NewsFeedList
    let scroll: Element
    private let wheelPoint: CGPoint?

    init(rows: [NewsFixtureRow], swipeArea: Bool, height: CGFloat = 755) throws {
        let start = ProcessInfo.processInfo.systemUptime
        TestTheme.once
        let list = NewsFeedList(scope: 0, scrollId: "feed0", surface: NewsLoomSurface())
        let libraries = LoomTelegramLibraries.registry()
        libraries.declare(LoomLibrary(name: "newsFixture", summary: "", functions: [LoomFunction("height", ["key"], kind: .pure, summary: "")]))
        libraries.implement("newsFixture.height") { [weak list] args in
            .double(Double(args[0].asInt.flatMap { list?.rows.row(forKey: $0)?.height } ?? 0))
        }
        libraries.implementSource("newsList.rows") { [weak list] _, call, update in
            list?.subscribe(view: call.origin as? LoomView, update: update) ?? {}
        }
        let feed = """
        ScrollView {
            List(spacing: 0) {
                for row in rows key row.key {
                    Rect().frame(height: newsFixture.height(row.key)).fillWidth().id("news_row_\\(row.key)")
                }
            }.fillWidth()
        }.fillWidth().fillHeight().id("feed0")
        """
        let body = swipeArea ? """
        ZStack(alignment: .topLeading) {
            ZStack(alignment: .topLeading) {
                \(feed)
            }.fillWidth().fillHeight().id("readerPage0")
        }.fillWidth().fillHeight().clip().onSwipeDrag(leading: true, trailing: true) { emit("tabSwipe", phase) }.id("readerPages")
        """ : feed
        let source = "import newsList\nimport newsFixture\n\nstate rows = [] from newsList.rows(0)\n\n" + body
        let document = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app)
        var context = LoomUIContext(theme: .light, localize: { $0 })
        context.libraries = libraries
        stage = NewsFeedStage(document: document, context: context, size: CGSize(width: 620, height: height))
        let view = stage.view
        self.list = list
        list.merge(NewsFeedUpdate(deleted: [], inserted: rows.enumerated().map { ($0.offset, $0.element as NewsRow) }, updated: [], scroll: .keep))
        view.updateNow()
        scroll = try XCTUnwrap(view.scrollElement(id: "feed0"))
        let rect = view.rect(of: scroll)
        wheelPoint = swipeArea ? CGPoint(x: rect.midX, y: rect.midY) : nil
        stage.start(at: start)
    }

    var view: LoomView { stage.view }
    var glides: Bool { view.isGliding(scroll) }
    var shown: CGFloat { view.visualScrollOffset(of: scroll).y }

    func readingRow() -> (id: AnyHashable, top: CGFloat)? {
        guard let visible = view.scrollPosition(of: scroll), let key = visible.key.asInt,
              let first = view.frame(ofElement: NewsFeedRows.elementId(key)) else { return nil }
        let line = first.minY - visible.offset + scroll.frame.height / 3
        let rows = view.elements(where: { NewsFeedRows.rowKey(elementId: $0.style.id) != nil })
        for row in rows {
            let id = row.style.id
            guard let frame = view.frame(ofElement: id), frame.maxY > line else { continue }
            guard let key = NewsFeedRows.rowKey(elementId: id), let item = list.rows.row(forKey: key) else { return nil }
            return (item.stableId, visible.offset + frame.minY - first.minY)
        }
        return nil
    }

    func frame() {
        let deadline = Date(timeIntervalSinceNow: 1.0 / 120)
        while Date() < deadline { _ = RunLoop.current.run(mode: .default, before: deadline) }
        stage.step(1.0 / 120)
    }

    func step(_ interval: TimeInterval) { stage.step(interval) }

    func frames(_ count: Int) { for _ in 0 ..< count { frame() } }

    func wheel(_ delta: Int32, phase: Int64 = 0, momentum: Int64 = 0) throws {
        try stage.wheel(delta, phase: phase, momentum: momentum, on: scroll, at: wheelPoint)
    }

    func settle(at offset: CGFloat) {
        view.scroll(scroll, toOffset: offset, animated: false)
        view.updateNow()
        frames(30)
    }
}
