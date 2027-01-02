import XCTest
@testable import LoomCore
@testable import LoomCompiler
import LoomTelegram

final class HorizontalScrollTests: XCTestCase {
    func testThemeStripLaysCardsOutLikeHorizontalThemeView() throws {
        let source = """
        state themes = [["id": "a", "title": "Day", "image": "theme:a"], ["id": "b", "title": "Night", "image": "theme:b", "loading": true], ["id": "c", "title": "Tinted", "image": "theme:c", "platform": true, "isNew": true]]
        state selected = "b"
        Card(trailing: 0) { ThemeStrip(themes: themes, selected: selected) }
        """
        let rt = LoomRustSession(document: try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: LoomTelegramLibraries.registry(), trust: .app))
        _ = rt.flush()
        FixedMeasurer().layout(rt, in: CGSize(width: 400, height: 300))
        var strip: Element?
        var cards: [Element] = []
        rt.root.forEachDescendant { e in
            if e.kind == .hscroll { strip = e }
            if e.style.onTap != nil { cards.append(e) }
        }
        let s = try XCTUnwrap(strip)
        XCTAssertEqual(s.frame.height, 74)
        XCTAssertEqual(s.contentSize.width, 5 + 3 * 90 + 10)
        XCTAssertEqual(s.layoutChildren.filter { $0.style.id.hasPrefix("theme.") }.map { $0.frame.minX }, [5, 95, 185])
        XCTAssertEqual(cards.map { $0.style.id }, ["a", "b", "c"])
        XCTAssertEqual(cards.map { $0.frame.size }, Array(repeating: CGSize(width: 80, height: 55), count: 3))
        func inStrip(_ e: Element) -> CGRect {
            var r = e.frame
            var p = e.layoutParent
            while let x = p, x !== s { r = r.offsetBy(dx: x.frame.minX, dy: x.frame.minY); p = x.layoutParent }
            return r
        }
        XCTAssertEqual(cards.map { inStrip($0).origin }, [CGPoint(x: 15, y: 0), CGPoint(x: 105, y: 0), CGPoint(x: 195, y: 0)])
        XCTAssertEqual(cards.map { $0.style.borderWidth }, [1, 2, 1])
        XCTAssertEqual(cards[1].style.accessibilityRole, "radioButton")
        var spinners = 0, badges = 0
        rt.root.forEachDescendant { e in
            if e.kind == .spinner { spinners += 1 }
            if e.kind == .image && e.style.image == "icon.newBadge" { badges += 1 }
        }
        XCTAssertEqual(spinners, 1)
        XCTAssertEqual(badges, 1)
    }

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
