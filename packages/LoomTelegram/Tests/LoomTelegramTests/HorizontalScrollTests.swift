import XCTest
@testable import LoomCore
@testable import LoomCompiler
import LoomTelegram

final class HorizontalScrollTests: XCTestCase {
    private func strip(_ count: Int, reveal: String, width: CGFloat = 300, center: Bool = false) throws -> (LoomRuntime, LayoutEngine, Element) {
        let source = """
        state count = \(count)
        state selected = "\(reveal)"
        ScrollView {
            VStack(spacing: 0) {
                Text("top").frame(height: 40)
                ScrollView(.horizontal, reveal: selected\(center ? ", justify: .center" : "")) {
                    Spacer().frame(width: 5)
                    for i in range(count) key i { Rect().frame(width: 90, height: 74).id("t\\(i)") }
                    Spacer().frame(width: 10)
                }
                Text("bottom").frame(height: 40)
            }
        }
        """
        let rt = LoomRuntime(document: try LoomCompiler.compile(source))
        _ = rt.flush()
        let layout = LayoutEngine(measurer: FixedMeasurer())
        layout.layout(rt.root, in: CGSize(width: width, height: 400))
        var found: Element?
        rt.root.forEachDescendant { if $0.kind == .hscroll { found = $0 } }
        return (rt, layout, try XCTUnwrap(found))
    }

    private func relayout(_ rt: LoomRuntime, _ layout: LayoutEngine, width: CGFloat = 300) {
        _ = rt.flush()
        layout.layout(rt.root, in: CGSize(width: width, height: 400))
    }

    func testHorizontalCompilesToItsOwnKindAndRevealLivesInText() throws {
        let doc = try LoomCompiler.compile("ScrollView(.horizontal, reveal: \"a\") { Text(\"x\") }")
        let node = doc.nodes[Int(doc.root)]
        XCTAssertEqual(node.kind, .hscroll)
        XCTAssertEqual(node.prop(.text), .constant(.string("a")))
        XCTAssertEqual(try LoomCompiler.compile("ScrollView(axis: \"horizontal\") { Text(\"x\") }").nodes.last?.kind, .hscroll)
        XCTAssertEqual(try LoomCompiler.compile("ScrollView(.vertical) { Text(\"x\") }").nodes.last?.kind, .scroll)
        XCTAssertThrowsError(try LoomCompiler.compile("ScrollView(reveal: \"a\") { Text(\"x\") }"))
        XCTAssertThrowsError(try LoomCompiler.compile("ScrollView(.diagonal) { Text(\"x\") }"))
    }

    func testChildrenRunLeftToRightAndTheStripTakesTheirHeight() throws {
        let (_, _, s) = try strip(12, reveal: "")
        XCTAssertEqual(s.frame, CGRect(x: 0, y: 40, width: 300, height: 74))
        XCTAssertEqual(s.contentSize, CGSize(width: 5 + 12 * 90 + 10, height: 74))
        let cards = s.layoutChildren.filter { $0.kind == .rect }
        XCTAssertEqual(cards.map { $0.frame.minX }, (0..<12).map { CGFloat(5 + $0 * 90) })
        XCTAssertTrue(cards.allSatisfy { $0.frame.minY == 0 && $0.frame.height == 74 })
        XCTAssertEqual(s.scrollOffset, .zero)
    }

    func testRevealCentresLikeTableViewCenterToVisible() throws {
        XCTAssertEqual(try strip(12, reveal: "t0").2.scrollOffset.x, 0)
        XCTAssertEqual(try strip(12, reveal: "t1").2.scrollOffset.x, 0, "already fully visible")
        XCTAssertEqual(try strip(12, reveal: "t8").2.scrollOffset.x, 725 - 105)
        XCTAssertEqual(try strip(12, reveal: "t11").2.scrollOffset.x, 1095 - 300, "clamped to the end")
        XCTAssertEqual(try strip(2, reveal: "t1").2.scrollOffset.x, 0, "content narrower than the strip")
        XCTAssertEqual(try strip(12, reveal: "t8", width: 301).2.scrollOffset.x, 725 - 105, "floor of a half point, as floorToScreenPixels and round give at 1x and 2x")
    }

    func testRevealRunsOnChangeOnlyAndKeepsAVisibleTarget() throws {
        let (rt, layout, s) = try strip(12, reveal: "t8")
        XCTAssertEqual(s.scrollOffset.x, 620)
        rt.set("selected", .string("t7"))
        relayout(rt, layout)
        XCTAssertEqual(s.scrollOffset.x, 620, "t7 is fully visible at 620")
        s.scrollOffset.x = 0
        rt.set("count", .int(12))
        relayout(rt, layout)
        XCTAssertEqual(s.scrollOffset.x, 0, "a relayout with the same target and width keeps the user's offset")
        rt.set("selected", .string("t10"))
        relayout(rt, layout)
        XCTAssertEqual(s.scrollOffset.x, 795)
    }

    func testRevealWaitsForItsTargetAndRerunsWhenTheContentWidthChanges() throws {
        let (rt, layout, s) = try strip(3, reveal: "t9")
        XCTAssertEqual(s.scrollOffset.x, 0)
        rt.set("count", .int(12))
        relayout(rt, layout)
        XCTAssertEqual(s.scrollOffset.x, 815 - 105)
        s.scrollOffset.x = 0
        rt.set("count", .int(14))
        relayout(rt, layout)
        XCTAssertEqual(s.scrollOffset.x, 815 - 105, "more content re-reveals a target that left the view, as legacy's rebuild does")
    }

    func testCenterJustifyAlwaysCentresLikeScrollableSegmentView() throws {
        XCTAssertEqual(try strip(12, reveal: "t0", center: true).2.scrollOffset.x, 0, "clamped at the start")
        XCTAssertEqual(try strip(12, reveal: "t2", center: true).2.scrollOffset.x, 5 + 2 * 90 + 45 - 150, "centred even when fully visible")
        XCTAssertEqual(try strip(12, reveal: "t11", center: true).2.scrollOffset.x, 1095 - 300, "clamped to the end")
        XCTAssertEqual(try strip(12, reveal: "t2", width: 301, center: true).2.scrollOffset.x, 230 - 150.5, "unrounded, as legacy")
        XCTAssertEqual(try strip(2, reveal: "t1", center: true).2.scrollOffset.x, 0)
    }

    func testCenterJustifyAnimatesOnlyRevealsAfterTheFirst() throws {
        let (rt, layout, s) = try strip(12, reveal: "t8", center: true)
        XCTAssertEqual(s.scrollOffset.x, 620)
        XCTAssertNil(s.takeRevealAnimation(), "the first reveal is placed, not animated")
        rt.set("selected", .string("t7"))
        relayout(rt, layout)
        XCTAssertEqual(s.scrollOffset.x, 530, "a visible target is centred too")
        XCTAssertEqual(s.takeRevealAnimation(), 620)
        XCTAssertNil(s.takeRevealAnimation())
        s.scrollOffset.x = 0
        rt.set("count", .int(12))
        relayout(rt, layout)
        XCTAssertEqual(s.scrollOffset.x, 0, "a relayout with the same target and width keeps the user's offset")
        XCTAssertNil(s.takeRevealAnimation())
    }

    func testShrinkingContentClampsTheOffset() throws {
        let (rt, layout, s) = try strip(12, reveal: "t11")
        XCTAssertEqual(s.scrollOffset.x, 795)
        rt.set("count", .int(4))
        relayout(rt, layout)
        XCTAssertEqual(s.scrollOffset.x, 75)
    }

    func testThemeStripLaysCardsOutLikeHorizontalThemeView() throws {
        let source = """
        state themes = [["id": "a", "title": "Day", "image": "theme:a"], ["id": "b", "title": "Night", "image": "theme:b", "loading": true], ["id": "c", "title": "Tinted", "image": "theme:c", "platform": true, "isNew": true]]
        state selected = "b"
        Card(trailing: 0) { ThemeStrip(themes: themes, selected: selected) }
        """
        let rt = LoomRuntime(document: try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: LoomTelegramLibraries.registry(), trust: .app))
        _ = rt.flush()
        LayoutEngine(measurer: FixedMeasurer()).layout(rt.root, in: CGSize(width: 400, height: 300))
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
        let rt = LoomRuntime(document: try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: LoomTelegramLibraries.registry(), trust: .app))
        _ = rt.flush()
        LayoutEngine(measurer: FixedMeasurer()).layout(rt.root, in: CGSize(width: 200, height: 300))
        var strip: Element?
        rt.root.forEachDescendant { if $0.kind == .hscroll { strip = $0 } }
        let s = try XCTUnwrap(strip)
        XCTAssertTrue(s.mapsVerticalWheel(dy: -1, precise: false))
        XCTAssertFalse(s.mapsVerticalWheel(dy: 1, precise: false), "at the start the page scrolls up")
        s.scrollOffset.x = s.furthestScrollOffset
        XCTAssertFalse(s.mapsVerticalWheel(dy: -1, precise: false), "at the end the page scrolls down")
    }

    func testAZeroWidthFirstLayoutDoesNotUseUpTheReveal() throws {
        let rt = LoomRuntime(document: try LoomCompiler.compile("""
        ScrollView(.horizontal, reveal: "t8") {
            for i in range(12) key i { Rect().frame(width: 90, height: 74).id("t\\(i)") }
        }
        """))
        _ = rt.flush()
        let layout = LayoutEngine(measurer: FixedMeasurer())
        layout.layout(rt.root, in: CGSize(width: 0, height: 74))
        XCTAssertEqual(rt.root.scrollOffset.x, 0)
        rt.root.invalidateLayout()
        layout.layout(rt.root, in: CGSize(width: 300, height: 74))
        XCTAssertEqual(rt.root.scrollOffset.x, 720 - 105)
    }
}
