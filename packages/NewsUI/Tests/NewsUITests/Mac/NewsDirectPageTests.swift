import LoomCompiler
import LoomTelegram
import LoomUI
import NewsRules
import UITestSupport
import XCTest
@testable import NewsUI

final class NewsDirectPageTests: XCTestCase {
    func testNewPostsKeepThePostThatIsReadOnADirectPage() throws {
        TestTheme.once
        let list = NewsFeedList(scope: 0, scrollId: "feed0", surface: NewsLoomSurface()), libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("newsList.rows") { _, call, update in list.subscribe(view: call.origin as? any LoomPageView, update: update) }
        let document = try LoomCompiler.compile("""
            import newsList
            state rows = [] from newsList.rows(0)
            ScrollView {
                List(spacing: 0) { for row in rows key row.key { Rect().frame(height: 300).fillWidth().id("news_row_\\(row.key)") }.rowHeight(300) }.fillWidth()
            }.fillWidth().fillHeight().id("feed0")
            """, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app)
        var context = LoomUIContext(theme: .light, localize: { $0 })
        context.libraries = libraries
        let app = LoomApplicationPage(id: "feed", document: document, context: context, initialState: [:], frame: CGRect(x: 0, y: 0, width: 600, height: 700), trust: .app)
        let page = try XCTUnwrap(app.platformView), window = NSWindow(contentRect: page.frame, styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = page
        defer { window.close() }
        XCTAssertNil(app.view)
        func posts(_ prefix: String, _ count: Int) -> NewsFeedUpdate {
            NewsFeedUpdate(deleted: [], inserted: (0 ..< count).map { ($0, NewsFixtureRow("\(prefix)\($0)", height: 300)) }, updated: [], scroll: .saveVisible)
        }
        app.startSources()
        list.viewAttached()
        list.merge(posts("old", 200))
        page.updateNow()
        list.scroll(toDocumentY: 3100, animated: false)
        XCTAssertEqual(list.documentOffset.y, 3100)
        let read = try XCTUnwrap(list.visibleItems().first).stableId, top = try XCTUnwrap(list.screenTop(stableId: read))
        list.merge(posts("new", 20))
        XCTAssertEqual(list.count, 220)
        XCTAssertEqual(list.documentOffset.y, 9100)
        XCTAssertEqual(list.screenTop(stableId: read), top)
        XCTAssertEqual(list.index(of: try XCTUnwrap(list.item(stableId: read))).flatMap(list.laidOutTop(index:)), 9000)
        XCTAssertEqual(list.visible()?.rows.first?.item.stableId, read)
        list.scrollToTop(animated: false)
        XCTAssertEqual(list.visible()?.rows.first?.item.stableId, AnyHashable("new0"))
    }
}
