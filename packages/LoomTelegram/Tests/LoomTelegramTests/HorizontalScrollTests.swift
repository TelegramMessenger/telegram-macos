import XCTest
@testable import LoomCore
@testable import LoomCompiler
import LoomTelegram

final class HorizontalScrollTests: XCTestCase {
    func testThemeStripHandsTheWheelToThePageAtItsEnds() throws {
        let source = """
        state themes = [["id": "a", "title": "Day", "image": "theme:a"], ["id": "b", "title": "Night", "image": "theme:b"], ["id": "c", "title": "Tinted", "image": "theme:c"]]
        ThemeStrip(themes: themes, selected: "a")
        """
        let rt = LoomRustSession(document: try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: LoomTelegramLibraries.registry(), trust: .app))
        _ = rt.flush()
        FixedMeasurer().layout(rt, in: CGSize(width: 200, height: 300))
        var strip: Element?
        rt.root.forEachDescendant { if $0.kind == .hscroll { strip = $0 } }
        let s = try XCTUnwrap(strip)
        XCTAssertTrue(!s.isPager && s.takesStripWheel(dx: 0, dy: -1, precise: false))
        XCTAssertFalse(s.takesStripWheel(dx: 0, dy: 1, precise: false), "at the start the page scrolls up")
        s.scrollOffset.x = s.furthestScrollOffset
        XCTAssertFalse(s.takesStripWheel(dx: 0, dy: -1, precise: false), "at the end the page scrolls down")
    }
}
